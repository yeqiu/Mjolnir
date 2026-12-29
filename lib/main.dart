import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'services/process_runner.dart';
import 'services/scrcpy_manager.dart';
import 'services/adb_quick_actions.dart';
import 'services/macos_bridge.dart';
import 'services/network_forward.dart';
import 'services/paired_wireless.dart';
import 'services/app_route_tracker.dart';
import 'services/device_info_parser.dart';
import 'services/device_icon_store.dart';
import 'services/device_remark_store.dart';
import 'services/mobile_link_host.dart';
import 'services/mobile_link_protocol.dart';
import 'services/mjolnir_workspace.dart';
import 'pages/device_detail_page.dart';
import 'pages/mobile_home.dart';
import 'models/device.dart';
import 'models/device_history.dart';
import 'widgets/android_version_avatar.dart';
import 'widgets/mobile_install_button.dart';
export 'models/device.dart';
export 'pages/mobile_home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isMacOS) {
    // Mjolnir is intentionally non-sandboxed. Recent file_picker_darwin
    // releases still guard NSOpenPanel behind App Sandbox entitlements unless
    // the host explicitly opts out, which otherwise breaks picker flows.
    await FilePicker.skipEntitlementsChecks();
  }
  if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
    try {
      await MjolnirWorkspace.ensure();
    } catch (_) {
      // The detail page retries and reports directory initialization errors.
    }
  }
  runApp(const MjolnirApp());
}

Future<ThemeMode> loadThemeMode() async {
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString('theme');
  return ThemeMode.values.firstWhere(
    (item) => item.name == saved,
    orElse: () => ThemeMode.system,
  );
}

Future<void> saveThemeMode(ThemeMode mode) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('theme', mode.name);
}

class MjolnirApp extends StatefulWidget {
  const MjolnirApp({super.key, this.forceDesktop});
  final bool? forceDesktop;

  @override
  State<MjolnirApp> createState() => _MjolnirAppState();
}

ThemeData _mjolnirTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff24ca98),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xff49e1b1) : const Color(0xff14ad80),
        onPrimary: dark ? const Color(0xff05261c) : Colors.white,
        primaryContainer: dark
            ? const Color(0xff1b4a3d)
            : const Color(0xffdff8ef),
        onPrimaryContainer: dark
            ? const Color(0xffb9ffe8)
            : const Color(0xff0a5b45),
        secondary: dark ? const Color(0xff8aa8ff) : const Color(0xff5279dc),
        onSecondary: dark ? const Color(0xff0d1d3e) : Colors.white,
        secondaryContainer: dark
            ? const Color(0xff26344f)
            : const Color(0xffedf2ff),
        onSecondaryContainer: dark
            ? const Color(0xffdce5ff)
            : const Color(0xff1e315c),
        surface: dark ? const Color(0xff111817) : const Color(0xffffffff),
        onSurface: dark ? const Color(0xffeff6f2) : const Color(0xff17201d),
        onSurfaceVariant: dark
            ? const Color(0xff9eafa8)
            : const Color(0xff65736d),
        surfaceContainerLowest: dark
            ? const Color(0xff0b100f)
            : const Color(0xffffffff),
        surfaceContainerLow: dark
            ? const Color(0xff15201d)
            : const Color(0xfff7faf8),
        surfaceContainer: dark
            ? const Color(0xff192520)
            : const Color(0xfff2f7f4),
        surfaceContainerHigh: dark
            ? const Color(0xff1f2d28)
            : const Color(0xffeaf2ee),
        surfaceContainerHighest: dark
            ? const Color(0xff293733)
            : const Color(0xffe3ece7),
        outline: dark ? const Color(0xff41524c) : const Color(0xffcbd9d2),
        outlineVariant: dark
            ? const Color(0xff293733)
            : const Color(0xffdde7e2),
        error: dark ? const Color(0xfff07c7c) : const Color(0xffe45f5f),
        onError: dark ? const Color(0xff2b0707) : Colors.white,
        errorContainer: dark
            ? const Color(0xff563030)
            : const Color(0xffffe4e4),
        onErrorContainer: dark
            ? const Color(0xffffdada)
            : const Color(0xff7a1717),
      );
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
  );
  final textTheme = base.textTheme.copyWith(
    headlineMedium: base.textTheme.headlineMedium?.copyWith(
      fontSize: 26,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.7,
    ),
    headlineSmall: base.textTheme.headlineSmall?.copyWith(
      fontSize: 22,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.45,
    ),
    titleLarge: base.textTheme.titleLarge?.copyWith(
      fontSize: 17,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.25,
    ),
    titleMedium: base.textTheme.titleMedium?.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.12,
    ),
    titleSmall: base.textTheme.titleSmall?.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w600,
    ),
    bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 13, height: 1.4),
    bodySmall: base.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.38,
      color: scheme.onSurfaceVariant,
    ),
  );
  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  return base.copyWith(
    textTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: controlShape,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: controlShape,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        side: BorderSide(color: scheme.outlineVariant),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: controlShape,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 16,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: dark ? const Color(0xff17231f) : const Color(0xfff7fbf9),
      contentTextStyle: TextStyle(
        color: dark ? const Color(0xffeff8f4) : const Color(0xff17201d),
      ),
      actionTextColor: dark ? const Color(0xff73ecc4) : const Color(0xff0f9f76),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 4,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: scheme.primary,
      unselectedLabelColor: scheme.onSurfaceVariant,
      indicatorColor: scheme.primary,
      dividerColor: Colors.transparent,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      decoration: BoxDecoration(
        color: dark ? const Color(0xff273631) : const Color(0xff17231f),
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(4),
      radius: const Radius.circular(999),
      crossAxisMargin: 8,
      mainAxisMargin: 6,
      interactive: true,
      trackVisibility: const WidgetStatePropertyAll(false),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        final emphasized =
            states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.dragged);
        return scheme.onSurfaceVariant.withValues(
          alpha: emphasized ? .62 : .28,
        );
      }),
    ),
  );
}

class _MjolnirAppState extends State<MjolnirApp> {
  ThemeMode mode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    loadThemeMode().then((value) {
      if (mounted) setState(() => mode = value);
    });
  }

  Future<void> setTheme(ThemeMode value) async {
    setState(() => mode = value);
    await saveThemeMode(value);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mjolnir',
      debugShowCheckedModeBanner: false,
      navigatorObservers: [appRouteTracker],
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _mjolnirTheme(Brightness.light),
      darkTheme: _mjolnirTheme(Brightness.dark),
      themeMode: mode,
      home: (widget.forceDesktop ?? (Platform.isMacOS || Platform.isWindows))
          ? DesktopHome(onTheme: setTheme, theme: mode)
          : const MobileHome(),
    );
  }
}

class Adb {
  Future<String>? _pathFuture;

  Future<String> get path async {
    final pending = _pathFuture;
    if (pending != null) return pending;
    final future = _preparePath();
    _pathFuture = future;
    try {
      return await future;
    } catch (_) {
      if (identical(_pathFuture, future)) _pathFuture = null;
      rethrow;
    }
  }

  Future<String> _preparePath() async {
    if (Platform.isWindows) {
      final tools = Directory(
        '${File(Platform.resolvedExecutable).parent.path}\\data\\platform-tools',
      );
      for (final name in ['adb.exe', 'AdbWinApi.dll', 'AdbWinUsbApi.dll']) {
        if (!await File('${tools.path}\\$name').exists()) {
          throw StateError('缺少内置 ADB 文件 $name，请完整解压 Mjolnir 后再启动');
        }
      }
      return '${tools.path}\\adb.exe';
    }
    final directory = await Directory.systemTemp.createTemp('mjolnir-adb-');
    final file = File('${directory.path}/adb');
    final data = await rootBundle.load('assets/platform_tools/adb_macos');
    await file.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    final result = await runProcess('/bin/chmod', [
      '700',
      file.path,
    ], timeout: const Duration(seconds: 10));
    if (result.exitCode != 0) throw Exception('无法设置 ADB 执行权限：${result.stderr}');
    return file.path;
  }

  Future<String> run(List<String> args) async {
    final result = await runProcess(
      await path,
      args,
      timeout: args.first == 'mdns'
          ? const Duration(seconds: 3)
          : const Duration(seconds: 20),
    );
    final output = '${result.stdout}'.trim();
    final error = '${result.stderr}'.trim();
    if (result.exitCode != 0 ||
        output.startsWith('failed') ||
        output.startsWith('unable to connect') ||
        output.startsWith('cannot connect') ||
        output.startsWith('error:')) {
      throw Exception([output, error].where((s) => s.isNotEmpty).join('\n'));
    }
    return output;
  }

  Future<String> pair(String address, String code) async {
    final separator = address.lastIndexOf(':');
    final port = int.tryParse(address.substring(separator + 1));
    if (separator <= 0 || port == null || port < 1 || port > 65535) {
      throw const FormatException('配对地址无效，请使用手机配对页面显示的 IP:端口');
    }
    final host = endpointHost(address);
    final interface = await localInterfaceFor(host);
    if (interface == null) return run(['pair', address, code]);
    final relay = await NetworkForward.start(
      host: host,
      port: port,
      interfaceName: interface,
    );
    try {
      final output = await run(['pair', relay.serial, code]);
      if (isAdbPairSuccess(output)) return output;
      return relay.connectionError ?? output;
    } catch (_) {
      if (relay.connectionError case final String message) {
        throw StateError(message);
      }
      rethrow;
    } finally {
      await relay.close();
    }
  }

  Future<List<MdnsService>> mdnsServices() async {
    final native = macosBonjourServices();
    var adbServices = <MdnsService>[];
    try {
      adbServices = parseMdnsServices(await run(['mdns', 'services']));
    } catch (_) {
      // Discovery is still available through the native browser.
    }
    return mergeAdbMdnsServices(await native, adbServices);
  }
}

class DesktopHome extends StatefulWidget {
  const DesktopHome({
    super.key,
    required this.onTheme,
    required this.theme,
    this.adb,
    this.workspace,
    this.scrcpy,
    this.deviceIcons,
  });
  final ValueChanged<ThemeMode> onTheme;
  final ThemeMode theme;
  final Adb? adb;
  final MjolnirWorkspace? workspace;
  final ScrcpyManager? scrcpy;
  final DeviceIconStore? deviceIcons;

  @override
  State<DesktopHome> createState() => _DesktopHomeState();
}

typedef _ScrcpyProgress = ({
  String stage,
  double? fraction,
  int received,
  int? total,
});

typedef _DeviceControlsState = ({
  bool busy,
  String? casting,
  _ScrcpyProgress? scrcpyProgress,
  List<Device> devices,
});

class _ScrcpyProgressBar extends StatelessWidget {
  const _ScrcpyProgressBar({required this.progress});

  final _ScrcpyProgress progress;

  @override
  Widget build(BuildContext context) {
    final fraction = progress.fraction;
    final total = progress.total;
    final label = fraction != null && total != null
        ? '${progress.stage} · ${(fraction * 100).floor()}% '
              '(${formatFileSize(progress.received)} / ${formatFileSize(total)})'
        : progress.received > 0
        ? '${progress.stage} · 已下载 ${formatFileSize(progress.received)}'
        : progress.stage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinearProgressIndicator(
          value: fraction,
          semanticsLabel: progress.stage,
        ),
        const SizedBox(height: 4),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _DesktopHomeState extends State<DesktopHome> with WidgetsBindingObserver {
  late final adb = widget.adb ?? Adb();
  late final scrcpy = widget.scrcpy ?? ScrcpyManager();
  final _remarks = DeviceRemarkStore();
  late final _deviceIcons = widget.deviceIcons ?? DeviceIconStore();
  // Mock ADB widget tests don't start a real reverse listener.
  late final MobileLinkHost? _mobileLink = widget.adb != null
      ? null
      : MobileLinkHost(
          runAdb: adb.run,
          adbPath: () => adb.path,
          workspace: _getWorkspace,
          onDisconnect: (device) async {
            if (!mounted) return;
            try {
              await disconnectDevice(device);
            } finally {
              if (mounted) await refresh();
            }
          },
          onFinished: _queueMobileTransferResult,
        );
  Future<void> _mobileNotifications = Future<void>.value();
  final _controls = ValueNotifier<_DeviceControlsState>((
    busy: false,
    casting: null,
    scrcpyProgress: null,
    devices: const [],
  ));
  List<Device> devices = [];
  Map<String, String> _historyEndpoints = {};
  Map<String, String> _legacyHistoryEndpoints = {};
  Map<String, Map<String, String>> _historyInfo = {};
  String? error;
  bool busy = false;
  bool _refreshing = false;
  bool? scrcpyInstalled;
  String? scrcpyVersion;
  Timer? timer;
  Timer? presenceTimer;
  bool _appActive = true;
  bool _timersStarted = false;
  bool _presenceChecking = false;
  int _refreshFailures = 0;
  DateTime? _refreshBackoffUntil;
  bool _openingDevicePage = false;
  Set<(String, String)> _lastAdbPresence = {};
  Future<MjolnirWorkspace>? _pendingWorkspace;
  final Set<String> rememberedWireless = {};
  final _pairedWireless = PairedWirelessReconnect();
  final Map<String, NetworkForward> _forwards = {};
  final Map<String, Future<String>> _pendingConnections = {};
  final Map<String, String> _forwardHosts = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadDeviceIcons());
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(
        () => rememberedWireless.addAll(prefs.getStringList('wireless') ?? []),
      );
      _loadHistoryInfo(prefs);
      refresh();
    });
    _pairedWireless.initialize().then((_) {
      if (!mounted) return;
      setState(() {});
      unawaited(_refreshHistoryAvailability());
    });
    refresh();
    checkScrcpy();
    _startTimers();
  }

  void _startTimers() {
    if (_timersStarted || !_appActive || !mounted) return;
    _timersStarted = true;
    timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_appActive && !busy && _canAutoRefresh) unawaited(refresh());
    });
    presenceTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_appActive && !busy && _canAutoRefresh) {
        unawaited(_refreshDevicePresence());
      }
    });
  }

  bool get _canAutoRefresh {
    final backoff = _refreshBackoffUntil;
    return backoff == null || !DateTime.now().isBefore(backoff);
  }

  void _stopTimers() {
    _timersStarted = false;
    timer?.cancel();
    timer = null;
    presenceTimer?.cancel();
    presenceTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final wasInactive = !_appActive;
      _appActive = true;
      _startTimers();
      if (wasInactive && mounted) {
        _refreshFailures = 0;
        _refreshBackoffUntil = null;
        unawaited(refresh());
        unawaited(checkScrcpy());
      }
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _appActive = false;
      _stopTimers();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTimers();
    unawaited(scrcpy.stop());
    _controls.dispose();
    _pairedWireless.dispose();
    if (_mobileLink case final MobileLinkHost link) unawaited(link.close());
    for (final forward in _forwards.values) {
      forward.close();
    }
    super.dispose();
  }

  void _publishControls() {
    _controls.value = (
      busy: busy,
      casting: scrcpy.runningSerial,
      scrcpyProgress: _scrcpyProgress,
      devices: devices,
    );
  }

  void _setBusy(bool value) {
    setState(() => busy = value);
    _publishControls();
  }

  Future<void> rememberWireless(String remote) async {
    if (!remote.contains(':') || !rememberedWireless.add(remote)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('wireless', rememberedWireless.toList());
  }

  Future<String> connectRemote(
    String remote, {
    bool remember = false,
    bool preferDirect = false,
  }) async {
    final pending = _pendingConnections.putIfAbsent(
      remote,
      () => _connectRemote(remote, preferDirect: preferDirect).whenComplete(() {
        _pendingConnections.remove(remote);
      }),
    );
    final output = await pending;
    if (remember && isAdbConnectSuccess(output)) await rememberWireless(remote);
    return output;
  }

  Future<String> _connectRemote(
    String remote, {
    required bool preferDirect,
  }) async {
    final separator = remote.lastIndexOf(':');
    if (separator <= 0) throw const FormatException('请输入 IP:端口');
    final host = endpointHost(remote);
    final port = int.tryParse(remote.substring(separator + 1));
    if (port == null || port < 1 || port > 65535) {
      throw const FormatException('端口无效');
    }
    if (preferDirect) {
      try {
        final output = await adb.run(['connect', remote]);
        if (isAdbConnectSuccess(output)) return output;
      } catch (_) {
        // Fall back to the Wi-Fi interface tunnel if the direct route fails.
      }
    }
    final interface = await localInterfaceFor(host);
    NetworkForward? forward;
    if (interface != null) {
      forward =
          _forwards[remote] ??
          await NetworkForward.start(
            host: host,
            port: port,
            interfaceName: interface,
          );
      if (!mounted) {
        await forward.close();
        return '';
      }
      _forwards[remote] = forward;
      _forwardHosts[forward.serial] = remote;
    }
    var connected = false;
    try {
      final output = await adb.run(['connect', forward?.serial ?? remote]);
      connected = isAdbConnectSuccess(output);
      if (!connected && forward?.connectionError != null) {
        throw StateError(forward!.connectionError!);
      }
      return output;
    } catch (_) {
      if (forward?.connectionError case final String message) {
        throw StateError(message);
      }
      rethrow;
    } finally {
      if (!connected && forward != null) await _discardForward(remote, forward);
    }
  }

  Future<void> _discardForward(String remote, NetworkForward forward) async {
    if (!identical(_forwards[remote], forward)) return;
    _forwards.remove(remote);
    _forwardHosts.remove(forward.serial);
    await forward.close();
  }

  Future<String> disconnectDevice(Device device) async {
    final targetSerial = device.wirelessConnected
        ? (device.wirelessSerial ?? device.serial)
        : device.serial;
    // Drop only the live wireless transports. Saved routes are used for
    // manual reconnect from history and must survive an ordinary disconnect.
    final targets = {
      targetSerial,
      ...device.wirelessTransports,
    }.where(isAdbWirelessSerial);
    String message = '';
    for (final serial in targets) {
      final endpoint =
          _forwardHosts[serial] ??
          (serial == targetSerial ? device.wirelessEndpoint : null) ??
          serial;
      try {
        final output = await adb.run(['disconnect', serial]);
        _pairedWireless.noteDisconnected(serial, endpoint);
        if (serial == targetSerial) message = output;
      } catch (_) {
        if (targets.length == 1) rethrow;
        // An alias might already be gone; still disconnect the others.
      } finally {
        final forward = _forwards[endpoint];
        if (forward != null) await _discardForward(endpoint, forward);
      }
    }
    return message;
  }

  Future<void> checkScrcpy() async {
    try {
      final installed = await scrcpy.executable != null;
      final version = installed ? await scrcpy.installedVersion : null;
      if (mounted) {
        setState(() {
          scrcpyInstalled = installed;
          scrcpyVersion = version;
        });
      }
    } catch (_) {
      if (mounted) setState(() => scrcpyInstalled = false);
    }
  }

  Future<String> _tryAdb(List<String> args) async {
    try {
      return await adb.run(args);
    } catch (_) {
      return '';
    }
  }

  Future<void> _populateDeviceStats(Device device) async {
    final previousIdentity = device.remarkIdentity;
    try {
      final results = await Future.wait([
        _tryAdb([
          '-s',
          device.serial,
          'shell',
          'getprop',
          'ro.build.version.release',
        ]),
        _tryAdb(['-s', device.serial, 'shell', 'dumpsys', 'battery']),
        _tryAdb([
          '-s',
          device.serial,
          'shell',
          'df',
          '-k',
          '/storage/emulated/0',
        ]),
        _tryAdb([
          '-s',
          device.serial,
          'shell',
          'settings',
          'get',
          'global',
          'device_name',
        ]),
        _tryAdb(['-s', device.serial, 'shell', 'ip', '-4', 'addr', 'show']),
        _tryAdb(['-s', device.serial, 'shell', 'getprop', 'ro.serialno']),
      ]);
      final stats = parseDeviceStats(
        androidVersion: results[0],
        batteryOutput: results[1],
        dfOutput: results[2],
        deviceNameOutput: results[3],
      );
      device.battery = stats.batteryPercent;
      device.deviceName = stats.deviceName;
      device.ip = parseWlanIp(results[4]);
      final hardwareSerial = results[5].trim();
      device.hardwareSerial = hardwareSerial.isEmpty ? null : hardwareSerial;
      device.androidVersion = stats.androidVersion;
      device.storageText = stats.storageLabel;
      device.details = stats.androidVersion.isEmpty
          ? '设备信息暂不可用'
          : 'Android ${stats.androidVersion}${stats.storageLabel.isEmpty ? '' : ' · ${stats.storageLabel}'}';
      final currentIdentity = device.remarkIdentity;
      if (previousIdentity != currentIdentity) {
        try {
          await Future.wait([
            _remarks.migrateIdentity(previousIdentity, currentIdentity),
            _deviceIcons.migrateIdentity(previousIdentity, currentIdentity),
          ]);
        } catch (_) {
          // Metadata migration is best-effort and must not hide device stats.
        }
      }
    } catch (_) {
      device.details = '设备信息暂不可用';
    }
  }

  Future<List<Device>> _populateAndMerge(List<Device> raw) async {
    final groups = groupMdnsTransports(raw);
    await Future.wait(
      groups.map((group) async {
        group.sort((a, b) => compareDeviceTransports(a, b, _forwardHosts));
        for (final device in group) {
          if (device.state != 'device') break;
          await _populateDeviceStats(device);
          // Only probe another alias if the preferred transport failed.
          if (device.androidVersion?.isNotEmpty == true) break;
        }
      }),
    );
    return mergeDuplicateDevices(raw, _forwardHosts);
  }

  Set<(String, String)> _adbPresence(Iterable<AdbDeviceEntry> entries) => {
    for (final entry in entries)
      if (_isVisibleAdbTransport(entry)) (entry.serial, entry.state),
  };

  bool _isVisibleAdbTransport(AdbDeviceEntry entry) =>
      entry.state != 'offline' &&
      !(entry.state != 'device' &&
          isLoopbackHost(endpointHost(entry.serial)) &&
          !_forwardHosts.containsKey(entry.serial));

  Future<void> _refreshDevicePresence() async {
    if (!_appActive ||
        !_canAutoRefresh ||
        _presenceChecking ||
        _refreshing ||
        busy) {
      return;
    }
    _presenceChecking = true;
    try {
      final visible = _adbPresence(
        parseAdbDevices(await adb.run(['devices', '-l'])),
      );
      // Compare raw transports with the previous raw snapshot, not the
      // deduplicated cards (which can represent multiple ADB rows).
      if (visible.length != _lastAdbPresence.length ||
          !visible.containsAll(_lastAdbPresence)) {
        await refresh();
      }
    } catch (_) {
      // The full refresh timer handles transient ADB failures.
    } finally {
      _presenceChecking = false;
    }
  }

  Future<void> refresh() async {
    if (!_appActive || _refreshing) return;
    _refreshing = true;
    // A connect can create a forward while `adb devices` is running. Do not
    // use that earlier device snapshot to tear down a newly opened relay.
    final existingForwards = _forwards.entries
        .where((entry) => !_pendingConnections.containsKey(entry.key))
        .toList();
    try {
      var entries = parseAdbDevices(await adb.run(['devices', '-l']));
      for (final entry in entries) {
        final serial = entry.serial;
        final remote = _forwardHosts[serial] ?? serial;
        final stale = entry.state == 'offline' && isAdbWirelessSerial(serial);
        final orphanRelay =
            entry.state != 'device' &&
            isLoopbackHost(endpointHost(serial)) &&
            !_forwardHosts.containsKey(serial);
        if ((!stale && !orphanRelay) ||
            _pendingConnections.containsKey(remote)) {
          continue;
        }
        try {
          await adb.run(['disconnect', serial]);
        } catch (_) {
          // The stale transport may already be gone from the ADB server.
        }
      }
      final activeConnectedSerials = entries
          .where((device) => device.state == 'device')
          .map((device) => device.serial)
          .toSet();
      for (final entry in existingForwards) {
        if (!activeConnectedSerials.contains(entry.value.serial) &&
            !_pendingConnections.containsKey(entry.key)) {
          await _discardForward(entry.key, entry.value);
        }
      }
      final activeForwardSerials = _forwards.values
          .map((forward) => forward.serial)
          .toSet();
      _forwardHosts.removeWhere(
        (serial, _) => !activeForwardSerials.contains(serial),
      );
      final presence = _adbPresence(entries);
      final visibleDevices = await _populateAndMerge([
        for (final entry in entries)
          if (_isVisibleAdbTransport(entry))
            Device(entry.serial, entry.state, entry.description, entry.model),
      ]);
      try {
        await _remarks.load();
      } catch (_) {
        // Local note storage must not prevent devices from being listed.
      }
      _lastAdbPresence = presence;
      if (mounted) {
        setState(() {
          devices = visibleDevices;
          error = null;
        });
        _publishControls();
        _rememberConnectedDeviceInfo(visibleDevices);
        unawaited(_refreshHistoryAvailability());
        _mobileLink?.sync(visibleDevices);
      }
      _refreshFailures = 0;
      _refreshBackoffUntil = null;
    } catch (e) {
      _refreshFailures++;
      final seconds = _refreshFailures >= 3 ? 60 : 30;
      _refreshBackoffUntil = DateTime.now().add(Duration(seconds: seconds));
      if (mounted) setState(() => error = e.toString());
    } finally {
      _refreshing = false;
    }
  }

  Future<void> action(Future<String> Function() work) async {
    if (busy) return;
    _setBusy(true);
    try {
      final result = await work();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.isEmpty ? '操作完成' : result)),
        );
      }
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  Set<String> _activeRemotes(Iterable<AdbDeviceEntry> entries) => {
    for (final entry in entries)
      if (entry.state == 'device') _forwardHosts[entry.serial] ?? entry.serial,
  };

  Future<Set<String>> _readActiveRemotes() async =>
      _activeRemotes(parseAdbDevices(await _tryAdb(['devices', '-l'])));

  Future<void> _refreshHistoryAvailability() async {
    if (_pairedWireless.knownGuids.isEmpty && rememberedWireless.isEmpty) {
      return;
    }
    try {
      final services = await adb.mdnsServices().timeout(
        const Duration(seconds: 3),
      );
      final endpoints = <String, String>{};
      for (final guid in _pairedWireless.knownGuids) {
        final endpoint = adbConnectCandidates(services, guid: guid).firstOrNull;
        if (endpoint != null) endpoints[guid] = endpoint;
      }
      final legacy = <String, String>{};
      for (final remote in rememberedWireless) {
        final host = endpointHost(remote).toLowerCase();
        final service = services
            .where(
              (service) =>
                  service.type.contains('_adb-tls-connect._tcp') &&
                  endpointHost(service.address).toLowerCase() == host,
            )
            .firstOrNull;
        if (service != null) legacy[remote] = service.address;
      }
      if (!mounted) return;
      setState(() {
        _historyEndpoints = endpoints;
        _legacyHistoryEndpoints = legacy;
      });
      _rememberConnectedDeviceInfo(devices);
    } catch (_) {
      // Discovery is passive and best-effort; stored history remains visible.
    }
  }

  Future<void> connectLegacyHistory(String remembered) async {
    if (busy) return;
    _setBusy(true);
    try {
      final endpoint = _legacyHistoryEndpoints[remembered] ?? remembered;
      final result = await connectRemote(endpoint, preferDirect: true);
      if (!isAdbConnectSuccess(result)) {
        throw StateError('设备无法连接。请在手机上开启无线调试或重新切换无线连接后重试。');
      }
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))),
        );
      }
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  Future<void> _loadHistoryInfo(SharedPreferences prefs) async {
    final raw = prefs.getString('pairedWirelessInfo');
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted) return;
      setState(
        () => _historyInfo = {
          for (final entry in decoded.entries)
            if (entry.value is Map)
              entry.key: Map<String, String>.from(entry.value as Map),
        },
      );
    } catch (_) {
      // Ignore stale/corrupted optional display metadata.
    }
  }

  Future<void> _forgetHistoryDevice(HistoryDevice entry, String name) async {
    if (busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('忘记设备？'),
        content: Text('从此电脑的历史设备列表移除 $name。不会更改手机上的无线调试配对或备注。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('忘记设备'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await action(() async {
      final prefs = await SharedPreferences.getInstance();
      final guids = {for (final route in entry.transports) ?route.guid};
      final endpoints = {
        for (final route in entry.transports) ?route.remembered,
      };
      await _pairedWireless.forgetGuids(guids);
      if (endpoints.isNotEmpty) {
        rememberedWireless.removeAll(endpoints);
        await prefs.setStringList('wireless', rememberedWireless.toList());
      }
      _historyInfo = Map.of(_historyInfo);
      for (final route in entry.transports) {
        _historyInfo.remove(route.key);
      }
      await _persistHistoryInfo(jsonEncode(_historyInfo));
      return '已从历史设备移除';
    });
  }

  void _rememberConnectedDeviceInfo(List<Device> connected) {
    final next = DeviceHistory(_historyInfo).updated(
      devices: connected,
      guids: _pairedWireless.knownGuids,
      remembered: rememberedWireless,
      guidEndpoints: {..._historyEndpoints, ..._pairedWireless.connected.value},
      forwards: _forwardHosts,
    );
    final encoded = jsonEncode(next);
    if (encoded == jsonEncode(_historyInfo)) return;
    setState(() => _historyInfo = next);
    unawaited(_persistHistoryInfo(encoded));
  }

  Future<void> _persistHistoryInfo(String encoded) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (encoded == jsonEncode(_historyInfo)) {
        await prefs.setString('pairedWirelessInfo', encoded);
      }
    } catch (_) {
      // Keep the in-memory history even if local preferences are unavailable.
    }
  }

  Future<void> connectHistoryDevice(String guid) async {
    if (busy) return;
    _setBusy(true);
    try {
      final services = await _pairedWireless.discoverForUserConnection(
        adb.mdnsServices,
      );
      final candidates = adbConnectCandidates(services, guid: guid);
      if (candidates.isEmpty) {
        throw StateError(
          '设备当前不可连接。请在手机上重新开启“无线调试”，并确保手机与电脑处于同一网络；如仍失败，请重新扫码配对。',
        );
      }
      String? lastError;
      for (final endpoint in candidates) {
        try {
          final output = await connectRemote(endpoint, preferDirect: true);
          if (isAdbConnectSuccess(output)) {
            _pairedWireless.noteConnected(guid, endpoint);
            await refresh();
            return;
          }
          lastError = output;
        } catch (e) {
          lastError = e.toString();
        }
      }
      throw StateError(
        '无线连接失败。请确认手机无线调试仍开启；必要时重新扫码配对。${lastError == null ? '' : '\n$lastError'}',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))),
        );
      }
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  Future<String> connectAfterPairing(
    String pairingAddress,
    String output,
  ) async {
    final guid = adbPairingGuid(output);
    if (guid == null) {
      // Older ADB output without a GUID can only match the current pairing IP.
      return finishAdbPairing(
        adb,
        pairingAddress,
        (remote) => connectRemote(remote, remember: true),
        pairingOutput: output,
        isCancelled: () => !mounted,
      );
    }
    return _pairedWireless.finishPairing(guid, () async {
      if (!mounted) return '';
      return finishAdbPairing(
        adb,
        pairingAddress,
        (remote) async {
          final response = await connectRemote(remote);
          if (isAdbConnectSuccess(response)) {
            _pairedWireless.noteConnected(guid, remote);
            if (mounted) unawaited(refresh());
          }
          return response;
        },
        pairingOutput: output,
        findExisting: (candidates) async {
          final active = activeAdbConnectEndpoint(
            await _readActiveRemotes(),
            guid,
            [
              if (_pairedWireless.connected.value[guid] case final String known)
                known,
              ...candidates,
            ],
          );
          if (active == null) return false;
          _pairedWireless.noteConnected(guid, active);
          if (mounted) unawaited(refresh());
          return true;
        },
        continueInBackground: true,
        isCancelled: () => !mounted,
      );
    });
  }

  Future<void> connectDialog({bool pairing = false}) async {
    final form = GlobalKey<FormState>();
    var address = '';
    var code = '';
    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(pairing ? '使用配对码配对' : '连接设备'),
        content: SizedBox(
          width: 360,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  onChanged: (value) => address = value,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: pairing ? '手机配对页面显示的 IP:端口' : '设备 IP:端口',
                    hintText: pairing
                        ? '192.168.1.10:37123'
                        : '192.168.1.10:5555',
                  ),
                  validator: (input) {
                    final value = input?.trim() ?? '';
                    final separator = value.lastIndexOf(':');
                    final port = int.tryParse(value.substring(separator + 1));
                    return separator > 0 &&
                            port != null &&
                            port > 0 &&
                            port <= 65535
                        ? null
                        : '请输入有效的 IP:端口';
                  },
                ),
                if (pairing)
                  TextFormField(
                    onChanged: (value) => code = value,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '六位配对码'),
                    validator: (value) =>
                        RegExp(r'^\d{6}$').hasMatch(value?.trim() ?? '')
                        ? null
                        : '请输入六位数字配对码',
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, [address.trim(), code.trim()]);
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    await action(() async {
      if (!pairing) {
        return connectRemote(result[0], remember: true, preferDirect: true);
      }
      String output;
      try {
        output = await adb.pair(result[0], result[1]);
      } catch (error) {
        throw StateError('配对失败：${describePairFailure('$error')}');
      }
      if (!isAdbPairSuccess(output)) {
        throw StateError('配对失败：${describePairFailure(output)}');
      }
      return connectAfterPairing(result[0], output);
    });
  }

  _ScrcpyProgress? get _scrcpyProgress => switch (scrcpy.progress) {
    final String stage => (
      stage: stage,
      fraction: scrcpy.downloadFraction,
      received: scrcpy.downloadReceived,
      total: scrcpy.downloadTotal,
    ),
    null => null,
  };

  Future<void> _openScrcpyGithub() async {
    try {
      await scrcpy.openProjectPage();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('无法打开 scrcpy GitHub 页面：$error')));
      }
    }
  }

  Future<bool> _showScrcpyInstallFailure(Object error) async {
    final retry = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('scrcpy 下载或安装失败'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(child: SelectableText('$error')),
        ),
        actions: [
          TextButton(
            onPressed: _openScrcpyGithub,
            child: const Text('打开 GitHub'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('重试'),
          ),
        ],
      ),
    );
    return retry == true;
  }

  Future<void> launchScrcpy(Device device) async {
    if (busy || scrcpy.running) return;
    _setBusy(true);
    try {
      while (mounted) {
        try {
          if (await scrcpy.executable != null &&
              await scrcpy.installedVersion != null) {
            break;
          }
          await scrcpy.install(() {
            if (mounted) {
              setState(() {});
              _publishControls();
            }
          });
          final version = await scrcpy.installedVersion;
          if (mounted) {
            setState(() {
              scrcpyInstalled = true;
              scrcpyVersion = version;
            });
          }
          break;
        } catch (error) {
          if (!mounted || !await _showScrcpyInstallFailure(error)) return;
        }
      }
      if (!mounted) return;
      await scrcpy.start(
        device.serial,
        await adb.path,
        onExit: () {
          if (mounted) {
            setState(() {});
            _publishControls();
          }
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('投屏已启动')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('投屏失败：$e')));
      }
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  Future<void> stopScrcpy() async {
    if (busy || !scrcpy.running) return;
    _setBusy(true);
    try {
      await scrcpy.stop();
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  Future<MjolnirWorkspace> _getWorkspace() async {
    if (widget.workspace case final MjolnirWorkspace workspace) {
      return workspace;
    }
    try {
      return await (_pendingWorkspace ??= MjolnirWorkspace.ensure());
    } catch (_) {
      _pendingWorkspace = null;
      rethrow;
    }
  }

  void _queueMobileTransferResult(
    Device device,
    MobileTransferProgress progress,
    String directory,
  ) {
    _mobileNotifications = _mobileNotifications
        .then((_) async {
          if (!mounted) return;
          await showDialog<void>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text(
                progress.failed == 0
                    ? '手机传输完成'
                    : progress.succeeded == 0
                    ? '手机传输失败'
                    : '手机传输部分完成',
              ),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_remarks.listTitleFor(device)),
                    const SizedBox(height: 8),
                    Text(
                      '成功 ${progress.succeeded}/${progress.total} 项 · 失败 ${progress.failed} 项',
                    ),
                    if (directory.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      SelectableText(directory),
                    ],
                    if (progress.errors.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: SingleChildScrollView(
                          child: SelectableText(progress.errors.join('\n')),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                if (directory.isNotEmpty &&
                    (Platform.isMacOS || Platform.isWindows))
                  TextButton(
                    onPressed: () => openDesktopTarget(directory),
                    child: const Text('打开所在目录'),
                  ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('关闭'),
                ),
              ],
            ),
          );
        })
        .catchError((_) {});
  }

  Future<void> _loadDeviceIcons() async {
    try {
      await _deviceIcons.load();
      _refreshDevicePresentation();
    } catch (_) {
      // A local data directory failure must not prevent devices from loading.
    }
  }

  Future<void> _saveDeviceRemark(Device device, String remark) async {
    await _remarks.save(device, remark);
    _refreshDevicePresentation();
  }

  Future<void> _saveDeviceIcon(String identity, Uint8List icon) async {
    await _deviceIcons.save(identity, icon);
    _refreshDevicePresentation();
  }

  void _refreshDevicePresentation() {
    if (!mounted) return;
    // Refresh the home card and the ValueListenableBuilder on the detail route
    // immediately, without querying ADB or remounting the current page.
    setState(() => devices = List.of(devices));
    _publishControls();
  }

  Future<void> _openDevicePage(Device device) async {
    if (_openingDevicePage) return;
    _openingDevicePage = true;
    try {
      MjolnirWorkspace workspace;
      try {
        workspace = await _getWorkspace();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('无法创建 Mjolnir 数据目录：$error')));
        }
        return;
      }
      final adbPath = await adb.path;
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ValueListenableBuilder<_DeviceControlsState>(
            valueListenable: _controls,
            builder: (_, controls, _) {
              final current =
                  controls.devices
                      .where((item) => item.serial == device.serial)
                      .firstOrNull ??
                  controls.devices
                      .where(
                        (item) =>
                            item.state == 'device' &&
                            (item.wirelessSerial == device.serial ||
                                (device.hardwareSerial != null &&
                                    device.hardwareSerial ==
                                        item.hardwareSerial)),
                      )
                      .firstOrNull;
              final shown = current ?? device;
              final casting =
                  controls.casting != null &&
                  (controls.casting == shown.serial ||
                      controls.casting == shown.wirelessSerial ||
                      controls.casting == device.serial);
              final canCast =
                  casting ||
                  (current?.state == 'device' && controls.casting == null);
              final wireless =
                  shown.wirelessConnected || isAdbWirelessSerial(shown.serial);
              final mobileApk = workspace.mobileApk;
              return DeviceDetailPage(
                key: ValueKey(shown.serial),
                device: shown,
                adbPath: adbPath,
                workspace: workspace,
                remark: _remarks.remarkFor(shown),
                customIcon: _deviceIcons.iconForIdentity(shown.remarkIdentity),
                onSaveIcon: (icon) =>
                    _saveDeviceIcon(shown.remarkIdentity, icon),
                onSaveRemark: (value) => _saveDeviceRemark(shown, value),
                quickActionStatus: controls.scrcpyProgress == null
                    ? null
                    : _ScrcpyProgressBar(progress: controls.scrcpyProgress!),
                quickActionButtons: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: casting ? '正在投屏' : '投屏/控制',
                      onPressed: controls.busy || !canCast || casting
                          ? null
                          : () => launchScrcpy(shown),
                      icon: Icon(casting ? Icons.cast_connected : Icons.cast),
                    ),
                    MobileInstallButton(
                      serial: shown.serial,
                      online: current?.state == 'device',
                      busy: controls.busy,
                      apk: mobileApk,
                      runAdb: adb.run,
                      install: (file) async {
                        final result = await AdbQuickActions(
                          adbPath: adbPath,
                          serial: shown.serial,
                          workspace: workspace,
                        ).installApkFiles([file]);
                        if (mounted) {
                          _mobileLink?.sync(
                            devices,
                            reconfigureSerial: shown.serial,
                          );
                        }
                        return result;
                      },
                    ),
                    if (!wireless)
                      IconButton(
                        tooltip: '切换无线',
                        onPressed: controls.busy || current?.state != 'device'
                            ? null
                            : () => switchWireless(shown),
                        icon: const Icon(Icons.wifi),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      );
      if (mounted) await refresh();
    } finally {
      _openingDevicePage = false;
    }
  }

  Future<void> switchWireless(Device device) async {
    await action(() async {
      final output = await adb.run([
        '-s',
        device.serial,
        'shell',
        'ip',
        '-4',
        'addr',
        'show',
        'wlan0',
      ]);
      final match = RegExp(r'\binet\s+(\d+\.\d+\.\d+\.\d+)/')
          .firstMatch(output);
      if (match == null) throw Exception('无法获取手机网络地址，请确保手机连接 Wi-Fi');
      final host = match.group(1)!;
      await adb.run(['-s', device.serial, 'tcpip', '5555']);
      await Future<void>.delayed(const Duration(seconds: 2));
      return connectRemote('$host:5555', remember: true);
    });
  }

  Widget _buildBrandTitle() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Image.asset(
            'assets/branding/mjolnir_mark.png',
            width: 30,
            height: 30,
          ),
        ),
        const SizedBox(width: 10),
        const Text('Mjolnir'),
      ],
    );
  }

  Widget _buildScrcpyLink(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final status = scrcpy.installing
        ? (scrcpy.progress ?? '安装中')
        : scrcpy.running
        ? '运行中'
        : scrcpyInstalled == null
        ? '检测中'
        : scrcpyInstalled!
        ? (scrcpyVersion == null ? '需更新' : '已安装 ${scrcpyVersion!}')
        : '未安装';
    return Tooltip(
      message: '在浏览器打开 scrcpy GitHub 主页',
      child: TextButton.icon(
        key: const Key('scrcpy-github-link'),
        onPressed: _openScrcpyGithub,
        style: TextButton.styleFrom(
          foregroundColor: colors.onSurfaceVariant,
          backgroundColor: colors.surfaceContainerLow,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
            side: BorderSide(color: colors.outlineVariant),
          ),
        ),
        icon: Icon(
          scrcpy.running ? Icons.cast_connected : Icons.cast,
          size: 15,
        ),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'scrcpy：$status',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.open_in_new, size: 12),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title, String hint) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 10),
      child: Row(
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const Spacer(),
          Text(
            hint,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant.withValues(alpha: .8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyHomeState(String title, String subtitle) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              Icons.devices_other_outlined,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceCard(Device device) {
    final colors = Theme.of(context).colorScheme;
    final wirelessOnly = isAdbWirelessSerial(device.serial);
    final endpoint =
        _forwardHosts[device.serial] ??
        (wirelessOnly ? device.serial : device.ip ?? device.serial);
    final connectionLabel = device.state != 'device'
        ? device.state
        : wirelessOnly
        ? '无线连接'
        : device.wirelessConnected
        ? 'USB 已连接 · 无线已连接'
        : 'USB 已连接';
    final battery = device.battery;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openDevicePage(device),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 15, 14, 15),
          child: Row(
            children: [
              AndroidVersionAvatar(
                version: device.androidVersion,
                radius: 27,
                customIcon: _deviceIcons.iconForIdentity(device.remarkIdentity),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _remarks.listTitleFor(device),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$endpoint · $connectionLabel',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (device.details != null || battery != null) ...[
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          if (device.details != null)
                            Text(
                              device.details!,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          if (battery != null)
                            Text(
                              '电量 $battery%',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: battery < 20
                                        ? colors.error
                                        : colors.onSurfaceVariant,
                                    fontWeight: battery < 20
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (device.state == 'device') ...[
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 340),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 5,
                    runSpacing: 5,
                    children: [
                      IconButton(
                        tooltip: '投屏/控制',
                        onPressed: busy || scrcpy.running
                            ? null
                            : () => launchScrcpy(device),
                        style: IconButton.styleFrom(
                          backgroundColor: colors.surface,
                          side: BorderSide(color: colors.outlineVariant),
                        ),
                        icon: const Icon(Icons.cast, size: 19),
                      ),
                      IconButton(
                        tooltip: '停止投屏',
                        onPressed:
                            !busy &&
                                scrcpy.runningSerial != null &&
                                (scrcpy.runningSerial == device.serial ||
                                    scrcpy.runningSerial ==
                                        device.wirelessSerial)
                            ? stopScrcpy
                            : null,
                        style: IconButton.styleFrom(
                          backgroundColor: colors.surface,
                          side: BorderSide(color: colors.outlineVariant),
                        ),
                        icon: const Icon(Icons.stop_circle_outlined, size: 19),
                      ),
                      if (!wirelessOnly)
                        OutlinedButton(
                          onPressed: busy || device.wirelessConnected
                              ? null
                              : () => switchWireless(device),
                          child: Text(
                            device.wirelessConnected ? '无线已连接' : '切换无线',
                          ),
                        ),
                      if (wirelessOnly || device.wirelessConnected)
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => action(() => disconnectDevice(device)),
                          child: Text(wirelessOnly ? '断开' : '断开无线'),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHistoryCard(HistoryDevice entry) {
    final colors = Theme.of(context).colorScheme;
    final transport = entry.transport;
    final guid = transport.guid;
    final remembered = transport.remembered;
    final endpoint = transport.endpoint;
    final name = _remarks.listTitleForIdentity(entry.identity, entry.title);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(
          children: [
            AndroidVersionAvatar(
              version: entry.version,
              radius: 24,
              customIcon: _deviceIcons.iconForIdentity(entry.identity),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Opacity(
                opacity: endpoint == null ? .62 : 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      endpoint ?? (remembered ?? '当前不可连接 · 请开启手机无线调试'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.tonalIcon(
              onPressed: busy
                  ? null
                  : guid != null
                  ? () => connectHistoryDevice(guid)
                  : () => connectLegacyHistory(remembered!),
              icon: const Icon(Icons.wifi, size: 17),
              label: const Text('连接'),
            ),
            const SizedBox(width: 2),
            IconButton(
              tooltip: '忘记设备',
              onPressed: busy ? null : () => _forgetHistoryDevice(entry, name),
              icon: Icon(Icons.delete_outline, color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final history = DeviceHistory(_historyInfo).offline(
      devices: devices,
      guids: _pairedWireless.knownGuids,
      remembered: rememberedWireless,
      guidEndpoints: _historyEndpoints,
      legacyEndpoints: _legacyHistoryEndpoints,
      forwards: _forwardHosts,
    );
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 24,
        title: _buildBrandTitle(),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: colors.outlineVariant),
        ),
        actions: [
          _buildScrcpyLink(context),
          const SizedBox(width: 8),
          PopupMenuButton<ThemeMode>(
            tooltip: '外观',
            initialValue: widget.theme,
            onSelected: widget.onTheme,
            itemBuilder: (_) => const [
              PopupMenuItem(value: ThemeMode.system, child: Text('跟随系统')),
              PopupMenuItem(value: ThemeMode.light, child: Text('浅色')),
              PopupMenuItem(value: ThemeMode.dark, child: Text('深色')),
            ],
            icon: const Icon(Icons.brightness_6_outlined),
          ),
          IconButton(
            onPressed: busy ? null : refresh,
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 14),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final centeredInset = constraints.maxWidth > 1080
              ? (constraints.maxWidth - 1080) / 2
              : 0.0;
          final horizontalInset = 30.0 + centeredInset;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontalInset,
                  26,
                  horizontalInset,
                  0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '设备',
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '管理已连接的 Android 设备，快速投屏、传文件或继续上次的连接。',
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 18),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.end,
                          children: [
                            OutlinedButton.icon(
                              onPressed: busy ? null : connectDialog,
                              icon: const Icon(Icons.add_link, size: 18),
                              label: const Text('手动连接'),
                            ),
                            OutlinedButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => connectDialog(pairing: true),
                              icon: const Icon(Icons.key, size: 18),
                              label: const Text('配对'),
                            ),
                            FilledButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => showPairQrDialog(
                                      context,
                                      PairQrDialog(
                                        adb: adb,
                                        onConnect: (remote) =>
                                            connectRemote(remote),
                                        onCompletePairing: connectAfterPairing,
                                        connectedPairedDevices:
                                            _pairedWireless.connected,
                                        onPaired: refresh,
                                      ),
                                    ),
                              icon: const Icon(Icons.qr_code_2, size: 18),
                              label: const Text('扫码配对'),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 17),
                    if (_scrcpyProgress case final progress?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _ScrcpyProgressBar(progress: progress),
                      )
                    else if (busy)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: LinearProgressIndicator(),
                      ),
                    if (error != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: colors.errorContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          error!,
                          style: TextStyle(color: colors.onErrorContainer),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    horizontalInset,
                    0,
                    horizontalInset,
                    12,
                  ),
                  children: [
                    _sectionHeader(
                      '当前连接的设备 (${devices.length})',
                      '前台每 5 秒检测在线状态',
                    ),
                    if (devices.isEmpty)
                      _emptyHomeState('暂无已连接设备', '扫码配对或手动连接一台 Android 设备')
                    else
                      for (final device in devices) ...[
                        _buildDeviceCard(device),
                        const SizedBox(height: 10),
                      ],
                    const SizedBox(height: 14),
                    _sectionHeader('历史设备 (${history.length})', '仅本机记录'),
                    if (history.isEmpty)
                      _emptyHomeState('暂无历史设备', '连接过的无线调试设备会出现在这里')
                    else
                      for (final entry in history) ...[
                        _buildHistoryCard(entry),
                        const SizedBox(height: 10),
                      ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

Color? batteryColor(int? percent) =>
    percent != null && percent < 20 ? Colors.red : null;

String adbPairingQrPayload(String serviceName, String password) =>
    'WIFI:T:ADB;S:$serviceName;P:$password;;';

String generateAdbPairingPassword({Random? random}) {
  final source = random ?? Random.secure();
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(
    12,
    (_) => alphabet[source.nextInt(alphabet.length)],
  ).join();
}

String generateAdbPairingServiceName({Random? random}) {
  final source = random ?? Random.secure();
  final suffix = List.generate(
    10,
    (_) => source.nextInt(16).toRadixString(16),
  ).join();
  // Match Android Studio's DNS-SD instance name format. This is a service
  // instance name, not the DNS-SD service type's 15-character label.
  return 'studio-$suffix';
}

bool _matchesPairingServiceName(String actual, String expected) =>
    normalizeAdbMdnsName(actual) == normalizeAdbMdnsName(expected);

Iterable<MdnsService> _matchingPairingServices(
  List<MdnsService> services,
  String expectedName,
) => services.where(
  (service) =>
      service.isPairing &&
      _matchesPairingServiceName(service.name, expectedName),
);

bool isAdbPairSuccess(String output) =>
    output.trimLeft().toLowerCase().startsWith('successfully paired to ');

bool _isPairAuthenticationError(String lower) =>
    lower.contains('wrong password') || lower.contains('authentication failed');

bool _mayBePairAuthenticationError(String output) {
  final lower = output.toLowerCase();
  return _isPairAuthenticationError(lower) ||
      lower.contains("couldn't read status message");
}

String describePairFailure(String output) {
  final value = output.trim();
  final lower = value.toLowerCase();
  if (_isPairAuthenticationError(lower)) {
    return 'ADB 未完成配对认证：配对凭据不匹配，或配对连接已中断';
  }
  if (lower.contains('connection refused') ||
      lower.contains('connection reset')) {
    return '手机拒绝了配对连接，请确认手机和电脑在同一局域网，并且无线调试保持开启';
  }
  if (lower.contains('timed out') || lower.contains('timeout')) {
    return '连接超时，请确认手机和电脑在同一局域网';
  }
  if (lower.contains('no route') || lower.contains('unreachable')) {
    return '无法访问手机地址，请检查局域网和 VPN 设置';
  }
  if (lower.contains("couldn't read status message")) {
    return 'ADB 未返回配对结果，可能是配对认证失败或连接中断';
  }
  return value.isEmpty ? '未知配对错误' : value;
}

bool isAdbConnectSuccess(String output) {
  final lower = output.toLowerCase();
  return lower.contains('connected to') &&
      !lower.contains('failed') &&
      !lower.contains('cannot') &&
      !lower.contains('unable');
}

String describeConnectFailure(String output) {
  final value = output.trim().replaceFirst(
    RegExp(r'^(Exception|Bad state): *'),
    '',
  );
  final lower = value.toLowerCase();
  if (lower.contains('refused')) {
    return '手机拒绝连接，无线调试连接端口可能已变化';
  }
  if (lower.contains('timed out') || lower.contains('timeout')) {
    return '连接超时';
  }
  if (lower.contains('no route') || lower.contains('unreachable')) {
    return '无法访问手机地址';
  }
  if (lower.contains('failed to authenticate')) return '手机未授权无线调试连接';
  if (lower.contains('failed to connect') ||
      lower.contains('unable to connect') ||
      lower.contains('cannot connect')) {
    return '无法建立无线调试连接';
  }
  return value.isEmpty ? '未知连接错误' : value;
}

Future<String> finishAdbPairing(
  Adb adb,
  String pairingAddress,
  Future<String> Function(String) connect, {
  String pairingOutput = '',
  int attempts = 12,
  bool Function()? isCancelled,
  bool continueInBackground = false,
  Future<bool> Function(List<String> candidates)? findExisting,
}) async {
  final guid = adbPairingGuid(pairingOutput);
  final failures = <String, ({int count, int poll})>{};
  String? lastFailure;
  if (!(isCancelled?.call() ?? false) &&
      findExisting != null &&
      await findExisting(const [])) {
    return '配对并连接成功';
  }
  for (var poll = 0; poll < attempts; poll++) {
    if (isCancelled?.call() ?? false) return '';
    var services = const <MdnsService>[];
    try {
      services = await adb.mdnsServices();
    } catch (_) {
      // mDNS may need a moment to publish the connect service.
    }
    // Several addresses or Bonjour collision suffixes can share this GUID.
    // Try newly discovered endpoints before retrying a failed one.
    final candidates = adbConnectCandidates(
      services,
      guid: guid,
      pairingAddress: pairingAddress,
    );
    if (isCancelled?.call() ?? false) return '';
    if (findExisting != null && await findExisting(candidates)) {
      return '配对并连接成功';
    }
    // ADB already attempts a native connect when pairing finishes. Allow a
    // short grace period for its transport to go online before opening a relay.
    final allowFallback = findExisting == null || poll > 0 || attempts == 1;
    final firstAttempts = candidates
        .where((address) => !failures.containsKey(address))
        .toList();
    final retries = candidates.where((address) {
      final failure = failures[address];
      return failure != null && failure.count == 1 && poll - failure.poll >= 3;
    }).toList();
    for (final address in [if (allowFallback) ...firstAttempts, ...retries]) {
      if (isCancelled?.call() ?? false) return '';
      String output;
      try {
        output = await connect(address);
      } catch (error) {
        output = '$error';
      }
      if (isAdbConnectSuccess(output)) return '配对并连接成功：$address';
      if (findExisting != null && await findExisting(candidates)) {
        return '配对并连接成功';
      }
      lastFailure = describeConnectFailure(output);
      failures[address] = (
        count: (failures[address]?.count ?? 0) + 1,
        poll: poll,
      );
    }
    if (poll < attempts - 1 && !(isCancelled?.call() ?? false)) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }
  if (continueInBackground) {
    return '已配对，正在等待手机的无线调试端口。请保持手机的「无线调试」开启；可以关闭此窗口，Mjolnir 会继续自动连接。';
  }
  return lastFailure == null
      ? '已配对，暂未发现连接端口。请保持手机的「无线调试」开启。'
      : '已配对，但自动连接失败：$lastFailure。';
}

Future<void> showPairQrDialog(BuildContext context, PairQrDialog dialog) async {
  final result = await showDialog<String>(
    context: context,
    builder: (_) => dialog,
  );
  if (context.mounted && result != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }
}

class PairQrDialog extends StatefulWidget {
  const PairQrDialog({
    super.key,
    required this.adb,
    required this.onConnect,
    required this.onPaired,
    this.onPair,
    this.onCompletePairing,
    this.connectedPairedDevices,
    this.serviceName,
    this.pairingCode,
  });

  final Adb adb;
  final Future<String> Function(String remote) onConnect;
  final VoidCallback onPaired;
  final Future<String> Function(String address, String code)? onPair;
  final Future<String> Function(String address, String output)?
  onCompletePairing;
  final ValueListenable<Map<String, String>>? connectedPairedDevices;
  final String? serviceName;
  final String? pairingCode;

  @override
  State<PairQrDialog> createState() => _PairQrDialogState();
}

class _PairQrDialogState extends State<PairQrDialog> {
  final random = Random.secure();
  late final String name =
      widget.serviceName ?? generateAdbPairingServiceName(random: random);
  late final String password =
      widget.pairingCode ?? generateAdbPairingPassword(random: random);
  Timer? timer;
  bool checking = false;
  int polls = 0;
  bool foundPairingService = false;
  bool pairAccepted = false;
  bool _successReported = false;
  String? pairedGuid;
  final failures = <String, ({int count, DateTime at, bool retryable})>{};
  String status = '请用手机扫描二维码（无线调试 → 使用二维码配对设备）';

  @override
  void initState() {
    super.initState();
    widget.connectedPairedDevices?.addListener(_checkDeferredConnection);
    timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => check());
    unawaited(check());
  }

  @override
  void didUpdateWidget(covariant PairQrDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.connectedPairedDevices != widget.connectedPairedDevices) {
      oldWidget.connectedPairedDevices?.removeListener(
        _checkDeferredConnection,
      );
      widget.connectedPairedDevices?.addListener(_checkDeferredConnection);
    }
  }

  void _finishSuccess(String message) {
    // Do not pop another route if the user has already dismissed the dialog.
    if (!mounted || _successReported) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    _successReported = true;
    timer?.cancel();
    if (route.isCurrent) {
      Navigator.of(context).pop(message);
    } else {
      // Another dialog might have opened above the pairing progress.
      // Complete only our route without dismissing that dialog.
      route.navigator!.removeRoute(route, message);
    }
  }

  void _checkDeferredConnection() {
    final guid = pairedGuid;
    if (!checking &&
        guid != null &&
        (widget.connectedPairedDevices?.value.containsKey(guid) ?? false)) {
      _finishSuccess('配对并连接成功');
    }
  }

  void _recordPairFailure(String address, String result) {
    failures[address] = (
      count: (failures[address]?.count ?? 0) + 1,
      at: DateTime.now(),
      retryable: !_mayBePairAuthenticationError(result),
    );
  }

  Future<String> _pairQrService(MdnsService service) async {
    final pair = widget.onPair ?? widget.adb.pair;
    Future<String> attempt(String code) async {
      try {
        return await pair(service.address, code);
      } catch (error) {
        return '$error';
      }
    }

    // Some Android Wi-Fi QR parsers wrap both the SSID and passphrase in
    // literal quotes. The advertised instance name tells us when to prefer
    // that variant. Keep the visible QR and the manual pairing code unchanged.
    if (!adbMdnsNameHasQuotes(service.name)) {
      return attempt(password);
    }
    final result = await attempt('"$password"');
    if (mounted &&
        !isAdbPairSuccess(result) &&
        _mayBePairAuthenticationError(result)) {
      // If the phone only quoted the name, try the original secret once.
      return attempt(password);
    }
    return result;
  }

  Future<void> check() async {
    if (checking || !mounted) return;
    checking = true;
    try {
      final services = await widget.adb.mdnsServices();
      if (!mounted) return;
      final candidates = _matchingPairingServices(services, name).toList();
      final advertised = candidates.map((entry) => entry.address).toSet();
      failures.removeWhere((address, _) => !advertised.contains(address));
      if (candidates.isEmpty) {
        polls++;
        if (polls == 10 && !foundPairingService) {
          setState(
            () => status = '还未发现手机配对服务。请确认两台设备在同一局域网，且电脑已允许 Mjolnir 访问本地网络。',
          );
        }
        return;
      }
      foundPairingService = true;
      polls = 0;
      final now = DateTime.now();
      // Try each advertised endpoint once before retrying any of them.
      // Bonjour often gives both IPv4 and link-local IPv6 for the same phone.
      final pairingService =
          candidates
              .where((entry) => !failures.containsKey(entry.address))
              .firstOrNull ??
          candidates.where((entry) {
            final failure = failures[entry.address]!;
            return failure.retryable &&
                failure.count < 3 &&
                now.difference(failure.at) >= const Duration(seconds: 4);
          }).firstOrNull;
      if (pairingService == null) return;
      if (mounted) {
        setState(() => status = '已发现手机配对服务，正在完成配对…');
      }
      final completePairing = widget.onCompletePairing;
      final result = await _pairQrService(pairingService);
      if (!isAdbPairSuccess(result)) {
        if (!mounted) return;
        _recordPairFailure(pairingService.address, result);
        setState(() => status = '配对失败：${describePairFailure(result)}');
        return;
      }

      timer?.cancel();
      if (mounted) {
        setState(() {
          pairAccepted = true;
          pairedGuid = adbPairingGuid(result);
          status = '配对成功，正在连接手机…';
        });
      }
      // Keep a successful pairing even if the user closed the QR dialog while
      // ADB was returning the result. The desktop owns the reconnect lifecycle.
      final String connected;
      if (completePairing != null) {
        connected = await completePairing(pairingService.address, result);
      } else {
        if (!mounted) return;
        connected = await finishAdbPairing(
          widget.adb,
          pairingService.address,
          widget.onConnect,
          pairingOutput: result,
          isCancelled: () => !mounted,
        );
      }
      if (!mounted) return;
      widget.onPaired();
      if (connected == '配对并连接成功' || connected.startsWith('配对并连接成功：')) {
        _finishSuccess(connected);
      } else {
        setState(() => status = connected);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => status = pairAccepted ? '已配对，但暂未连接：$error' : '配对失败：$error',
        );
      }
    } finally {
      checking = false;
      if (mounted) _checkDeferredConnection();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    widget.connectedPairedDevices?.removeListener(_checkDeferredConnection);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('二维码配对'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!pairAccepted) ...[
          SizedBox(
            width: 240,
            height: 240,
            child: QrImageView(
              data: adbPairingQrPayload(name, password),
              size: 240,
              backgroundColor: Colors.white,
            ),
          ),
          const SizedBox(height: 16),
        ],
        Text(status, textAlign: TextAlign.center),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}
