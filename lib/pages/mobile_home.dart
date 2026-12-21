import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/adb_media_service.dart';
import '../services/mobile_link_client.dart';
import '../services/mobile_link_protocol.dart';
import 'mobile_gallery_page.dart';

class MobileHome extends StatefulWidget {
  const MobileHome({super.key, this.platform, this.link});
  final MobilePlatform? platform;
  final MobileLinkClient? link;
  @override
  State<MobileHome> createState() => _MobileHomeState();
}

class _MobileHomeState extends State<MobileHome> with WidgetsBindingObserver {
  late final _platform = widget.platform ?? MobilePlatform();
  late final _link = widget.link ?? MobileLinkClient(_platform);
  final _progress = ValueNotifier<MobileTransferProgress?>(null);
  MobileConnectionInfo? _connection;
  Timer? _timer;
  bool _initial = true,
      _checking = false,
      _gallery = false,
      _submitting = false,
      _dialogOpen = false;
  bool _disconnecting = false;
  bool _returningFromBackground = false;
  DateTime? _disconnectStarted;
  int _misses = 0;
  int _pollGeneration = 0;
  bool _pollAgain = false;
  bool _foreground = true;
  String? _lastNotified;
  bool get _transferring => _submitting || _progress.value?.finished == false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      _lastNotified = (await SharedPreferences.getInstance()).getString(
        'lastMobileTransferNotice',
      );
    } catch (_) {}
    if (!mounted || !_foreground) return;
    _startPolling();
  }

  void _startPolling() {
    _foreground = true;
    _pollGeneration++;
    _timer?.cancel();
    _timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_poll()),
    );
    unawaited(_poll());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_returningFromBackground) {
        _returningFromBackground = false;
        // A launcher reopen always starts at the appropriate root page, not
        // a stale gallery or modal. The desktop transfer itself continues.
        if (_dialogOpen) Navigator.of(context, rootNavigator: true).maybePop();
        setState(() {
          _initial = true;
          _gallery = false;
        });
      }
      _startPolling();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _pollGeneration++;
      _timer?.cancel();
      // The Android runtime permission dialog may briefly pause the activity;
      // returning from that dialog must stay in the gallery.
      if (!_platform.requestingMediaPermission) _returningFromBackground = true;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _progress.dispose();
    super.dispose();
  }

  Future<void> _toast(String message) async {
    try {
      await _platform.toast(message);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  void _setProgress(MobileTransferProgress progress) {
    _progress.value = progress;
    if (progress.finished && _lastNotified != progress.id) {
      _lastNotified = progress.id;
      unawaited(_toast(progress.resultText));
      unawaited(
        SharedPreferences.getInstance()
            .then((p) => p.setString('lastMobileTransferNotice', progress.id))
            .catchError((_) => false),
      );
    }
  }

  Future<void> _poll() async {
    if (!_foreground) return;
    if (_checking) {
      _pollAgain = true;
      return;
    }
    _checking = true;
    final generation = _pollGeneration;
    try {
      final info = await _link.status();
      if (!mounted || generation != _pollGeneration) return;
      if (info == null) {
        _misses++;
        // A single dropped poll can occur while ADB switches transport.
        if (_initial || _connection == null || _misses >= 2 || _disconnecting) {
          final wasConnected = _connection != null;
          setState(() {
            _initial = false;
            _connection = null;
            _gallery = false;
            if (_disconnecting) {
              _disconnecting = false;
              _disconnectStarted = null;
            }
          });
          if (wasConnected) {
            if (_progress.value?.finished == false) {
              unawaited(_toast('电脑连接已断开，请重新连接查看传输结果'));
            } else {
              unawaited(_toast('已断开电脑连接'));
            }
          }
          if (_dialogOpen) {
            // Keep the running job on the desktop; its final status can be recovered on reconnect.
            Navigator.of(context, rootNavigator: true).maybePop();
          }
        }
        return;
      }
      _misses = 0;
      var disconnectedWireless = false, disconnectTimedOut = false;
      setState(() {
        _initial = false;
        _connection = info;
        if (info.transfer != null) {
          _setProgress(info.transfer!);
        } else if (!_submitting) {
          _progress.value = null;
        }
        if (_disconnecting && !info.wireless) {
          _disconnecting = false;
          _disconnectStarted = null;
          disconnectedWireless = true;
        } else if (_disconnecting &&
            _disconnectStarted != null &&
            DateTime.now().difference(_disconnectStarted!) >
                const Duration(seconds: 10)) {
          _disconnecting = false;
          _disconnectStarted = null;
          disconnectTimedOut = true;
        }
      });
      if (disconnectedWireless) unawaited(_toast('无线连接已断开，USB 仍已连接'));
      if (disconnectTimedOut) unawaited(_toast('无线连接尚未断开，请重试'));
    } finally {
      _checking = false;
      if (_pollAgain) {
        _pollAgain = false;
        if (mounted && _foreground) unawaited(_poll());
      }
    }
  }

  Future<bool> _send(List<AdbMediaItem> items) async {
    if (_connection == null || _transferring) return false;
    setState(() => _submitting = true);
    try {
      final job = await _link.transfer(newMobileLinkToken(), items);
      if (!mounted) return true;
      setState(() => _setProgress(job));
      unawaited(_showProgress());
      unawaited(_poll());
      return true;
    } catch (error) {
      if (mounted) {
        unawaited(_toast('传输请求失败：$error'));
        unawaited(_poll());
      }
      return false;
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _disconnect() async {
    if (_disconnecting || _transferring || _connection?.wireless != true) {
      return;
    }
    setState(() {
      _disconnecting = true;
      _disconnectStarted = DateTime.now();
    });
    try {
      await _link.disconnect();
      if (mounted) unawaited(_poll());
    } catch (error) {
      if (mounted) {
        setState(() {
          _disconnecting = false;
          _disconnectStarted = null;
        });
        unawaited(_toast('断开无线连接失败：$error'));
      }
    }
  }

  Future<void> _showProgress() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => ValueListenableBuilder<MobileTransferProgress?>(
        valueListenable: _progress,
        builder: (context, progress, _) => AlertDialog(
          title: Text(progress?.finished == true ? '传输结果' : '正在传输到电脑'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: progress?.fraction),
              const SizedBox(height: 12),
              Text(
                progress == null
                    ? '等待电脑端开始传输…'
                    : '已处理 ${progress.completed}/${progress.total} 项',
              ),
              if (progress?.currentName case final String name)
                Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (progress != null &&
                  !progress.finished &&
                  progress.totalBytes != null)
                Text(
                  '${(progress.receivedBytes / 1048576).toStringAsFixed(1)} / ${(progress.totalBytes! / 1048576).toStringAsFixed(1)} MB',
                ),
              if (progress?.finished == true) Text(progress!.resultText),
              if (progress?.finished != true)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('关闭此弹窗后，电脑端仍会继续传输。'),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
    _dialogOpen = false;
  }

  @override
  Widget build(BuildContext context) {
    final info = _connection;
    if (_initial) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('正在检查电脑连接…'),
            ],
          ),
        ),
      );
    }
    if (info == null) return _connectionPage(context);
    return PopScope(
      canPop: !_gallery,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _gallery) setState(() => _gallery = false);
      },
      child: _gallery
          ? MobileGalleryPage(
              platform: _platform,
              onBack: () => setState(() => _gallery = false),
              onTransfer: _send,
              transferring: _transferring,
              onProgress: _showProgress,
            )
          : _homePage(context, info),
    );
  }

  Widget _brandTitle() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.asset(
            'assets/branding/mjolnir_mark.png',
            width: 26,
            height: 26,
          ),
        ),
        const SizedBox(width: 8),
        const Text('Mjolnir'),
      ],
    );
  }

  Widget _connectionStep(BuildContext context, int number, String text) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 25,
          height: 25,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '$number',
            style: TextStyle(
              color: colors.onPrimaryContainer,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ],
    );
  }

  Widget _connectionPage(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: _brandTitle()),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Image.asset(
                        'assets/branding/mjolnir_mark.png',
                        width: 72,
                        height: 72,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '连接电脑',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '让电脑端 Mjolnir 发现并连接这台设备',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _connectionStep(
                            context,
                            1,
                            '在电脑端 Mjolnir 打开“扫码配对”',
                          ),
                          const SizedBox(height: 14),
                          _connectionStep(
                            context,
                            2,
                            '在手机开发者选项 > 无线调试中选择“使用二维码配对设备”',
                          ),
                          const SizedBox(height: 14),
                          _connectionStep(
                            context,
                            3,
                            '扫描电脑上的二维码，配对后电脑会自动连接',
                          ),
                          const SizedBox(height: 16),
                          Divider(color: colors.outlineVariant),
                          const SizedBox(height: 12),
                          Text(
                            '也可以通过 USB 连接电脑并允许 USB 调试。',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.link_off_rounded,
                          size: 16,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          '未通过 Mjolnir 连接',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () async {
                        try {
                          await _platform.openDeveloperSettings();
                        } catch (_) {
                          unawaited(_toast('无法打开开发者选项'));
                        }
                      },
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('打开开发者选项'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _homePage(BuildContext context, MobileConnectionInfo info) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: _brandTitle()),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Icon(
                              Icons.computer_rounded,
                              size: 34,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            '已连接电脑',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              info.label,
                              style: TextStyle(
                                color: colors.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          if (info.computerName.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              info.computerName,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ],
                          const SizedBox(height: 3),
                          Text(
                            info.platform,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 48,
                    child: FilledButton.icon(
                      key: const Key('mobile-open-gallery'),
                      onPressed: _disconnecting
                          ? null
                          : () => setState(() => _gallery = true),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('传输图片/视频'),
                    ),
                  ),
                  if (_transferring) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _showProgress,
                      icon: const Icon(Icons.sync, size: 18),
                      label: const Text('查看传输进度'),
                    ),
                  ],
                  if (info.wireless) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      key: const Key('mobile-disconnect'),
                      onPressed: _transferring || _disconnecting
                          ? null
                          : _disconnect,
                      icon: const Icon(Icons.link_off, size: 18),
                      label: Text(_disconnecting ? '正在断开连接…' : '断开连接'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }


}
