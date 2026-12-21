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

class _MobileInstallButtonState extends State<MobileInstallButton> {
  bool? _installed;
  bool _checking = false;
  bool _installing = false;
  int _generation = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void didUpdateWidget(covariant MobileInstallButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.online != widget.online ||
        oldWidget.serial != widget.serial) {
      _generation++;
      _installed = null;
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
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
    if (!widget.online || _checking || _installing) return;
    _checking = true;
    final generation = _generation;
    final installed = await _probe();
    _checking = false;
    if (!mounted) return;
    if (generation != _generation) {
      unawaited(_refresh());
      return;
    }
    // Also rebuild to pick up an APK added or removed while this page is open.
    setState(() => _installed = installed);
  }

  Future<void> _install() async {
    if (_installing || !widget.online || widget.busy || _installed != false) {
      return;
    }
    setState(() => _installing = true);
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
      if (mounted) setState(() => _installing = false);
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
