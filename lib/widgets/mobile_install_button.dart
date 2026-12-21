import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../services/mobile_link_protocol.dart';

class MobileInstallButton extends StatefulWidget {
  const MobileInstallButton({
    super.key,
    required this.serial,
    required this.online,
    required this.busy,
    required this.apk,
    required this.runAdb,
    required this.install,
  });

  final String serial;
  final bool online;
  final bool busy;
  final File apk;
  final Future<String> Function(List<String>) runAdb;
  final Future<String> Function(File) install;

  @override
  State<MobileInstallButton> createState() => _MobileInstallButtonState();
}

class _MobileInstallButtonState extends State<MobileInstallButton>
    with WidgetsBindingObserver {
  bool? _installed;
  bool _checking = false;
  bool _installing = false;
  bool _foreground = true;
  int _generation = 0;
  int _failureCount = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  void _scheduleNextProbe() {
    _timer?.cancel();
    if (!mounted || !_foreground || _installing) return;
    final seconds = _failureCount <= 1
        ? 15
        : _failureCount == 2
        ? 30
        : 60;
    _timer = Timer(Duration(seconds: seconds), () {
      if (mounted && _foreground && widget.online && !_installing) {
        unawaited(_refresh());
      } else if (mounted && _foreground) {
        _scheduleNextProbe();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      unawaited(_refresh());
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void didUpdateWidget(covariant MobileInstallButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.online != widget.online ||
        oldWidget.serial != widget.serial) {
      _generation++;
      _installed = null;
      _failureCount = 0;
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  Future<bool?> _probe() async {
    try {
      // An empty listing is a successful query for an absent package. Unlike
      // `pm path`, it lets us distinguish that from an ADB error.
      final output = await widget.runAdb([
        '-s',
        widget.serial,
        'shell',
        'pm',
        'list',
        'packages',
        mobileLinkPackage,
      ]);
      return output
          .split('\n')
          .any((line) => line.trim() == 'package:$mobileLinkPackage');
    } catch (_) {
      return null; // Never turn a failed probe into a cached "not installed".
    }
  }

  Future<void> _refresh() async {
    if (!_foreground || !widget.online || _checking || _installing) return;
    _checking = true;
    final generation = _generation;
    final installed = await _probe();
    _checking = false;
    if (!mounted) return;
    if (generation != _generation) {
      unawaited(_refresh());
      return;
    }
    _failureCount = installed == null ? _failureCount + 1 : 0;
    // Also rebuild to pick up an APK added or removed while this page is open.
    setState(() => _installed = installed);
    _scheduleNextProbe();
  }

  Future<void> _install() async {
    if (_installing || !widget.online || widget.busy || _installed != false) {
      return;
    }
    setState(() => _installing = true);
    _timer?.cancel();
    // Ignore any status poll that began before this install.
    final generation = ++_generation;
    String message;
    try {
      await widget.install(widget.apk);
      if (!mounted) return;
      final verified = generation == _generation ? await _probe() : null;
      if (!mounted) return;
      final installed = generation == _generation ? verified : null;
      setState(() => _installed = installed);
      message = switch (installed) {
        true => 'Mjolnir 手机端安装成功',
        false => 'APK 已安装，但未检测到 Mjolnir 手机端；请检查 APK。',
        null => 'APK 已安装，暂无法确认 Mjolnir 手机端状态。',
      };
    } catch (error) {
      message = '安装失败：$error';
    } finally {
      if (mounted) {
        setState(() => _installing = false);
        _scheduleNextProbe();
      }
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final apkExists = widget.apk.existsSync();
    final tooltip = _installing
        ? '正在安装 APK'
        : _installed == true
        ? 'Mjolnir 手机端已安装'
        : !apkExists
        ? '等待手机端 APK（放入 Downloads/mjolnir/mobile/mjolnir.apk）'
        : !widget.online
        ? '设备未连接'
        : _installed == null
        ? '暂无法确认手机端安装状态，正在重试'
        : '安装 Mjolnir 手机端';
    return IconButton(
      tooltip: tooltip,
      onPressed:
          widget.online &&
              !widget.busy &&
              !_installing &&
              _installed == false &&
              apkExists
          ? _install
          : null,
      icon: const Icon(Icons.install_mobile),
    );
  }
}
