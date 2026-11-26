import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../core/lan_discovery.dart';
import '../../core/network_detector.dart';
import '../../core/platform_bridge.dart';
import '../../core/proxy_engine.dart';
import '../../core/qr_pairing_helper.dart';
import '../widgets/glass_card.dart';

enum _AppStep { chooser, sender, receiver }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  _AppStep _currentStep = _AppStep.chooser;
  bool _isMiniTrayMode = false;

  late final AnimationController _pulseController;
  late final ProxyEngine _proxyEngine;
  late final LanDiscoveryService _lanDiscovery;

  List<DetectedNetworkAddress> _detectedAddresses = [];
  String _selectedHostIp = '192.168.43.1';
  final TextEditingController _httpPortCtrl =
      TextEditingController(text: '10808');
  final TextEditingController _socksPortCtrl =
      TextEditingController(text: '10809');
  final TextEditingController _dataLimitMbCtrl =
      TextEditingController(text: '0');

  final TextEditingController _senderPinCtrl = TextEditingController(text: '');
  bool _requireManualApproval = false;

  WifiDirectGroupInfo? _wifiDirectInfo;
  bool _isStartingWifiDirect = false;

  final TextEditingController _clientHostCtrl =
      TextEditingController(text: '192.168.43.1');
  final TextEditingController _clientPortCtrl =
      TextEditingController(text: '10808');
  final TextEditingController _clientPinCtrl = TextEditingController(text: '');
  bool _isClientConnected = false;
  bool _isTestingTunnel = false;
  ProxyTestResult? _lastTestResult;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();

    _proxyEngine = ProxyEngine(
      onStateChanged: () {
        if (mounted) setState(() {});
      },
    );
    _lanDiscovery = LanDiscoveryService(
      onHostsUpdated: () {
        if (!mounted) return;
        // Auto-fill receiver host when a TunSpot sender is discovered on LAN
        if (!_isClientConnected && _lanDiscovery.discoveredHosts.isNotEmpty) {
          final firstHost = _lanDiscovery.discoveredHosts.values.first;
          _clientHostCtrl.text = firstHost.host;
          _clientPortCtrl.text = firstHost.httpPort.toString();
        }
        setState(() {});
      },
    );
    _refreshNetworkInterfaces();
    _lanDiscovery.startListening();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _proxyEngine.stop();
    _lanDiscovery.stopBroadcasting();
    _lanDiscovery.stopListening();
    _httpPortCtrl.dispose();
    _socksPortCtrl.dispose();
    _dataLimitMbCtrl.dispose();
    _senderPinCtrl.dispose();
    _clientHostCtrl.dispose();
    _clientPortCtrl.dispose();
    _clientPinCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshNetworkInterfaces() async {
    final list = await NetworkDetector.detectHotspotAddresses();
    if (!mounted) return;
    setState(() {
      _detectedAddresses = list;
      if (list.isNotEmpty &&
          !list.any((element) => element.ip == _selectedHostIp)) {
        _selectedHostIp = list.first.ip;
      }
    });
  }

  Future<void> _toggleWifiDirectHotspot() async {
    if (_wifiDirectInfo?.active == true) {
      await PlatformBridge.stopWifiDirectHotspot();
      setState(() => _wifiDirectInfo = null);
      _showSnack('Wi-Fi Direct خاموش شد.');
      return;
    }

    setState(() => _isStartingWifiDirect = true);
    final info = await PlatformBridge.startWifiDirectHotspot();
    if (!mounted) return;
    setState(() {
      _isStartingWifiDirect = false;
      _wifiDirectInfo = info;
      if (info.active) {
        _selectedHostIp = info.ip;
      }
    });
    await _refreshNetworkInterfaces();
    _showSnack(info.message, isError: !info.active);
  }

  Future<void> _toggleSenderServer() async {
    if (_proxyEngine.isRunning) {
      await _proxyEngine.stop();
      _lanDiscovery.stopBroadcasting();
      await PlatformBridge.stopAndroidForegroundService();
      return;
    }

    await _refreshNetworkInterfaces();
    final httpPort = int.tryParse(_httpPortCtrl.text.trim()) ?? 10808;
    final socksPort = int.tryParse(_socksPortCtrl.text.trim()) ?? 10809;
    final limitMb = int.tryParse(_dataLimitMbCtrl.text.trim()) ?? 0;
    final pin = _senderPinCtrl.text.trim();
    _proxyEngine.dataLimitBytes = limitMb > 0 ? limitMb * 1024 * 1024 : 0;

    try {
      await _proxyEngine.start(
        displayHost: _selectedHostIp,
        httpPort: httpPort,
        socksPort: socksPort,
        pin: pin,
        manualApproval: _requireManualApproval,
      );
      await _lanDiscovery.startBroadcasting(
        hostIp: _selectedHostIp,
        httpPort: httpPort,
        socksPort: socksPort,
        pinRequired: pin.isNotEmpty,
      );
      await PlatformBridge.startAndroidForegroundService(
        host: _selectedHostIp,
        port: httpPort,
      );
    } catch (e) {
      if (mounted) {
        _showSnack('خطا در راه‌اندازی: $e', isError: true);
      }
    }
  }

  Future<void> _toggleClientConnection() async {
    final host = _clientHostCtrl.text.trim();
    final port = int.tryParse(_clientPortCtrl.text.trim()) ?? 10808;
    final pin = _clientPinCtrl.text.trim();

    if (_isClientConnected) {
      if (Platform.isWindows) {
        await PlatformBridge.clearWindowsSystemProxy();
      } else if (Platform.isAndroid) {
        await PlatformBridge.stopAndroidClientVpn();
      }
      setState(() {
        _isClientConnected = false;
        _lastTestResult = null;
      });
      return;
    }

    if (host.isEmpty) {
      _showSnack('آدرس فرستنده را وارد کنید.', isError: true);
      return;
    }

    if (pin.isNotEmpty) {
      final (authOk, authMsg) = await PlatformBridge.authenticatePinWithSender(
        host: host,
        httpPort: port,
        pin: pin,
      );
      if (!authOk) {
        _showSnack(authMsg, isError: true);
        return;
      }
    }

    if (Platform.isWindows) {
      final ok = await PlatformBridge.setWindowsSystemProxy(
        host: host,
        port: port,
      );
      setState(() => _isClientConnected = ok);
      if (ok) _runTunnelTest();
    } else if (Platform.isAndroid) {
      final ok = await PlatformBridge.startAndroidClientVpn(
        host: host,
        httpPort: port,
        socksPort: port + 1,
      );
      setState(() => _isClientConnected = ok);
      if (ok) _runTunnelTest();
    } else {
      final pacUrl = 'http://$host:$port/proxy.pac';
      await Clipboard.setData(ClipboardData(text: pacUrl));
      setState(() => _isClientConnected = true);
      _showSnack('لینک PAC آیفون کپی شد!');
      _runTunnelTest();
    }
  }

  Future<void> _runTunnelTest() async {
    final host = _clientHostCtrl.text.trim();
    final port = int.tryParse(_clientPortCtrl.text.trim()) ?? 10808;
    setState(() => _isTestingTunnel = true);

    final result = await PlatformBridge.testProxyTunnel(
      proxyHost: host,
      proxyPort: port,
    );

    if (!mounted) return;
    setState(() {
      _isTestingTunnel = false;
      _lastTestResult = result;
    });
    if (!result.success) {
      _showSnack(result.message, isError: true);
    }
  }

  void _copyText(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    _showSnack('$label کپی شد');
  }

  void _showSnack(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor:
            isError ? TunSpotColors.dangerRed : TunSpotColors.bgNavy,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        content: Text(
          msg,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          textDirection: TextDirection.rtl,
        ),
      ),
    );
  }

  // ===========================================================================
  // MAIN BUILD — CLEAN, BREATHABLE, ZERO CLUTTER
  // ===========================================================================
  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: TunSpotColors.bgDark,
        body: Stack(
          children: [
            // Soft Ambient Background Glows
            Positioned(
              top: -110,
              right: -90,
              child: _buildGlowOrb(
                color: TunSpotColors.accentOrange.withOpacity(0.22),
                size: 300,
              ),
            ),
            Positioned(
              bottom: -120,
              left: -90,
              child: _buildGlowOrb(
                color: TunSpotColors.accentCyan.withOpacity(0.20),
                size: 330,
              ),
            ),

            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: _isMiniTrayMode
                      ? _buildMiniTrayView()
                      : Column(
                          children: [
                            _buildCleanHeader(),
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 240),
                                child: switch (_currentStep) {
                                  _AppStep.chooser => _buildModeChooserView(),
                                  _AppStep.sender => _buildMinimalSenderView(),
                                  _AppStep.receiver =>
                                    _buildMinimalReceiverView(),
                                },
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // MINIMAL TOP HEADER
  // ===========================================================================
  Widget _buildCleanHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          if (_currentStep != _AppStep.chooser)
            IconButton(
              onPressed: () => setState(() => _currentStep = _AppStep.chooser),
              style: IconButton.styleFrom(
                backgroundColor: Colors.white.withOpacity(0.07),
              ),
              icon: const Icon(Icons.arrow_back_rounded,
                  color: Colors.white, size: 20),
              tooltip: 'بازگشت',
            )
          else
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.asset(
                'assets/images/logo.png',
                width: 38,
                height: 38,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.wifi_tethering_rounded,
                  color: TunSpotColors.accentOrange,
                  size: 28,
                ),
              ),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              switch (_currentStep) {
                _AppStep.chooser => 'TunSpot',
                _AppStep.sender => 'اشتراک VPN',
                _AppStep.receiver => 'دریافت VPN',
              },
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          if (Platform.isWindows)
            IconButton(
              onPressed: () => setState(() => _isMiniTrayMode = true),
              tooltip: 'حالت کوچک',
              icon: const Icon(Icons.picture_in_picture_alt_rounded,
                  color: TunSpotColors.textSecondary, size: 20),
            ),
          IconButton(
            onPressed: _showGuideAndLogsSheet,
            tooltip: 'راهنما و گزارش',
            icon: const Icon(Icons.help_outline_rounded,
                color: TunSpotColors.textSecondary, size: 21),
          ),
          if (_currentStep == _AppStep.sender)
            IconButton(
              onPressed: _showSenderSettingsSheet,
              tooltip: 'تنظیمات پیشرفته',
              icon: const Icon(Icons.settings_outlined,
                  color: Colors.white, size: 21),
            ),
        ],
      ),
    );
  }

  // ===========================================================================
  // STEP 0: TWO-BUTTON MODE CHOOSER («VPN بدهم» / «VPN بگیرم»)
  // ===========================================================================
  Widget _buildModeChooserView() {
    return Padding(
      key: const ValueKey('chooser'),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            'چه کاری انجام دهیم؟',
            style: TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'نقش این دستگاه را انتخاب کنید',
            style: TextStyle(
              color: TunSpotColors.textSecondary,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 32),
          Row(
            children: [
              Expanded(
                child: _buildRoleBigButton(
                  title: 'VPN بدهم',
                  subtitle: _proxyEngine.isRunning
                      ? '● در حال اشتراک'
                      : 'فرستنده هات‌اسپات',
                  icon: Icons.wifi_tethering_rounded,
                  accent: TunSpotColors.accentOrange,
                  isActive: _proxyEngine.isRunning,
                  onTap: () => setState(() => _currentStep = _AppStep.sender),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _buildRoleBigButton(
                  title: 'VPN بگیرم',
                  subtitle: _isClientConnected
                      ? '● متصل به VPN'
                      : 'گیرنده هات‌اسپات',
                  icon: Icons.bolt_rounded,
                  accent: TunSpotColors.accentCyan,
                  isActive: _isClientConnected,
                  onTap: () => setState(() => _currentStep = _AppStep.receiver),
                ),
              ),
            ],
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }

  Widget _buildRoleBigButton({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color accent,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: GlassCard(
        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 16),
        borderRadius: 26,
        borderColor:
            isActive ? accent : accent.withOpacity(0.28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.withOpacity(0.16),
                border: Border.all(color: accent.withOpacity(0.5), width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: accent.withOpacity(0.28),
                    blurRadius: 20,
                  ),
                ],
              ),
              child: Icon(icon, color: accent, size: 34),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isActive
                    ? TunSpotColors.successGreen
                    : TunSpotColors.textSecondary,
                fontSize: 12.5,
                fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // STEP 1: MINIMAL SENDER VIEW («VPN بدهم»)
  // ===========================================================================
  Widget _buildMinimalSenderView() {
    final running = _proxyEngine.isRunning;
    final pendingCount = _proxyEngine.pendingApprovalCount;

    return Padding(
      key: const ValueKey('sender'),
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        children: [
          // Compact Hotspot Type Switcher (Normal vs Wi-Fi Direct)
          if (Platform.isAndroid)
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildSmallSegment(
                    label: 'هات‌اسپات عادی',
                    selected: _wifiDirectInfo?.active != true,
                    onTap: () {
                      if (_wifiDirectInfo?.active == true) {
                        _toggleWifiDirectHotspot();
                      }
                    },
                  ),
                  _buildSmallSegment(
                    label: _isStartingWifiDirect
                        ? 'در حال ساخت...'
                        : 'Wi-Fi Direct',
                    selected: _wifiDirectInfo?.active == true,
                    onTap: () {
                      if (_wifiDirectInfo?.active != true &&
                          !_isStartingWifiDirect) {
                        _toggleWifiDirectHotspot();
                      }
                    },
                  ),
                ],
              ),
            ),

          if (_wifiDirectInfo?.active == true) ...[
            const SizedBox(height: 10),
            GestureDetector(
              onTap: () =>
                  _copyText(_wifiDirectInfo!.password, 'رمز Wi-Fi Direct'),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: TunSpotColors.accentCyan.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(
                      color: TunSpotColors.accentCyan.withOpacity(0.35)),
                ),
                child: Text(
                  '📶 ${_wifiDirectInfo!.ssid}  •  رمز: ${_wifiDirectInfo!.password}',
                  style: const TextStyle(
                    color: TunSpotColors.accentCyan,
                    fontSize: 12,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ),
          ],

          const Spacer(),

          // Center Breathing Pulse Orb Button
          _buildPulsePowerOrb(
            isActive: running,
            activeColor: TunSpotColors.accentOrange,
            idleColor: TunSpotColors.accentCyan,
            icon: running
                ? Icons.power_settings_new_rounded
                : Icons.wifi_tethering_rounded,
            onTap: _toggleSenderServer,
          ),

          const SizedBox(height: 24),

          Text(
            running ? 'در حال اشتراک VPN' : 'آماده اشتراک',
            style: TextStyle(
              color: running ? Colors.white : TunSpotColors.textSecondary,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),

          // Clean Address Pill (tap to copy when running, or tap to open settings)
          GestureDetector(
            onTap: running
                ? () => _copyText(
                      '${_proxyEngine.displayHost}:${_proxyEngine.httpPort}',
                      'آدرس اتصال',
                    )
                : _showSenderSettingsSheet,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: Colors.white12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$_selectedHostIp:${_httpPortCtrl.text}',
                    style: const TextStyle(
                      color: TunSpotColors.accentOrange,
                      fontFamily: 'monospace',
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    running ? Icons.copy_rounded : Icons.tune_rounded,
                    color: TunSpotColors.textSecondary,
                    size: 15,
                  ),
                ],
              ),
            ),
          ),

          const Spacer(),

          // Live Speed Strip (only numbers, zero clutter)
          if (running)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '⬇ ${formatBytes(_proxyEngine.downloadSpeedBps)}/s',
                    style: const TextStyle(
                      color: TunSpotColors.accentCyan,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: Text('•', style: TextStyle(color: Colors.white24)),
                  ),
                  Text(
                    '⬆ ${formatBytes(_proxyEngine.uploadSpeedBps)}/s',
                    style: const TextStyle(
                      color: TunSpotColors.accentOrange,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),

          // Compact Bottom Pill Bar (QR Code | Connected Devices Sheet | PAC Copy)
          Row(
            children: [
              if (running) ...[
                Expanded(
                  child: _buildBottomPillButton(
                    icon: Icons.qr_code_2_rounded,
                    label: 'کد QR',
                    accent: TunSpotColors.accentOrange,
                    onTap: _showQrModal,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: _buildBottomPillButton(
                  icon: Icons.people_alt_rounded,
                  label: pendingCount > 0
                      ? 'دستگاه‌ها ($pendingCount منتظر)'
                      : 'دستگاه‌ها (${_proxyEngine.activeClientsCount})',
                  accent: pendingCount > 0
                      ? TunSpotColors.accentAmber
                      : TunSpotColors.accentCyan,
                  onTap: _showConnectedDevicesSheet,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildBottomPillButton(
                  icon: Icons.tune_rounded,
                  label: 'تنظیمات',
                  accent: Colors.white70,
                  onTap: _showSenderSettingsSheet,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // STEP 2: MINIMAL RECEIVER VIEW («VPN بگیرم»)
  // ===========================================================================
  Widget _buildMinimalReceiverView() {
    final discoveredCount = _lanDiscovery.discoveredHosts.length;

    return Padding(
      key: const ValueKey('receiver'),
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        children: [
          // Subtle Auto-Discovery Status Pill
          if (discoveredCount > 0 && !_isClientConnected)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: TunSpotColors.successGreen.withOpacity(0.14),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                    color: TunSpotColors.successGreen.withOpacity(0.4)),
              ),
              child: Text(
                '✨ هات‌اسپات پیدا شد (${_clientHostCtrl.text})',
                style: const TextStyle(
                  color: TunSpotColors.successGreen,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),

          const Spacer(),

          // Center Breathing Pulse Orb Button
          _buildPulsePowerOrb(
            isActive: _isClientConnected,
            activeColor: TunSpotColors.successGreen,
            idleColor: TunSpotColors.accentCyan,
            icon: _isClientConnected
                ? Icons.check_rounded
                : Icons.bolt_rounded,
            onTap: _toggleClientConnection,
          ),

          const SizedBox(height: 24),

          Text(
            _isClientConnected ? 'متصل به VPN' : 'لمس برای اتصال',
            style: TextStyle(
              color: _isClientConnected
                  ? TunSpotColors.successGreen
                  : Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),

          // Editable Target IP Pill (Opens Bottom Sheet on Tap — No Text Boxes on Screen!)
          GestureDetector(
            onTap: _showReceiverTargetSheet,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: Colors.white12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${_clientHostCtrl.text}:${_clientPortCtrl.text}',
                    style: const TextStyle(
                      color: TunSpotColors.accentCyan,
                      fontFamily: 'monospace',
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.edit_rounded,
                    color: TunSpotColors.textSecondary,
                    size: 14,
                  ),
                ],
              ),
            ),
          ),

          if (_lastTestResult != null && _lastTestResult!.success) ...[
            const SizedBox(height: 14),
            Text(
              '🌍 ${_lastTestResult!.country}  •  ${_lastTestResult!.publicIp}  •  ${_lastTestResult!.latencyMs} ms',
              style: const TextStyle(
                color: TunSpotColors.accentCyan,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],

          const Spacer(),

          // Compact Bottom Action Row
          Row(
            children: [
              Expanded(
                child: _buildBottomPillButton(
                  icon: Icons.qr_code_scanner_rounded,
                  label: 'اسکن QR',
                  accent: TunSpotColors.accentOrange,
                  onTap: _showQrScannerSheet,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildBottomPillButton(
                  icon: Icons.network_check_rounded,
                  label: _isTestingTunnel ? 'در حال تست...' : 'تست پینگ',
                  accent: TunSpotColors.accentCyan,
                  onTap: _isTestingTunnel ? () {} : _runTunnelTest,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildBottomPillButton(
                  icon: Icons.edit_note_rounded,
                  label: 'تغییر آدرس',
                  accent: Colors.white70,
                  onTap: _showReceiverTargetSheet,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // SOFT PULSE ANIMATION ORB WIDGET
  // ===========================================================================
  Widget _buildPulsePowerOrb({
    required bool isActive,
    required Color activeColor,
    required Color idleColor,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final mainColor = isActive ? activeColor : idleColor;

    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 210,
        height: 210,
        child: AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            final t1 = _pulseController.value;
            final t2 = (_pulseController.value + 0.5) % 1.0;

            return Stack(
              alignment: Alignment.center,
              children: [
                if (isActive) ...[
                  Container(
                    width: 130 + (80 * t1),
                    height: 130 + (80 * t1),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: mainColor.withOpacity((1 - t1) * 0.55),
                        width: 2,
                      ),
                      color: mainColor.withOpacity((1 - t1) * 0.12),
                    ),
                  ),
                  Container(
                    width: 130 + (80 * t2),
                    height: 130 + (80 * t2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: mainColor.withOpacity((1 - t2) * 0.45),
                        width: 1.5,
                      ),
                    ),
                  ),
                ],
                child!,
              ],
            );
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            width: 132,
            height: 132,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isActive
                    ? [mainColor, mainColor.withOpacity(0.75)]
                    : [
                        Colors.white.withOpacity(0.12),
                        Colors.white.withOpacity(0.04),
                      ],
              ),
              border: Border.all(
                color: mainColor.withOpacity(isActive ? 0.9 : 0.45),
                width: 2.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: mainColor.withOpacity(isActive ? 0.45 : 0.18),
                  blurRadius: isActive ? 34 : 18,
                  spreadRadius: isActive ? 4 : 0,
                ),
              ],
            ),
            child: Icon(
              icon,
              color: Colors.white,
              size: 52,
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // BOTTOM SHEETS (CONNECTED DEVICES, SENDER SETTINGS, RECEIVER TARGET, QR)
  // ===========================================================================
  void _showConnectedDevicesSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: TunSpotColors.bgNavy,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final clients = _proxyEngine.clients.values.toList();
            return Directionality(
              textDirection: TextDirection.rtl,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildSheetHandle(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'دستگاه‌های متصل (${clients.length})',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (clients.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              _proxyEngine.resetStats();
                              setModalState(() {});
                            },
                            child: const Text('پاک کردن آمار'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (clients.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Text(
                          'هنوز دستگاهی متصل نشده است.',
                          style: TextStyle(color: TunSpotColors.textSecondary),
                        ),
                      )
                    else
                       ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 320),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: clients.length,
                          itemBuilder: (_, i) {
                            final c = clients[i];
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.05),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    c.isBlocked
                                        ? Icons.block
                                        : Icons.devices_rounded,
                                    color: c.isBlocked
                                        ? TunSpotColors.dangerRed
                                        : TunSpotColors.accentCyan,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          c.ip,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontFamily: 'monospace',
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        Text(
                                          '⬇ ${formatBytes(c.bytesDownloaded)}  •  ⬆ ${formatBytes(c.bytesUploaded)}',
                                          style: const TextStyle(
                                            color: TunSpotColors.textSecondary,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (c.isPendingApproval || !c.isAuthorized)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 6),
                                      child: FilledButton(
                                        onPressed: () {
                                          _proxyEngine.approveClient(c.ip);
                                          setModalState(() {});
                                        },
                                        style: FilledButton.styleFrom(
                                          backgroundColor:
                                              TunSpotColors.successGreen,
                                        ),
                                        child: const Text('تایید',
                                            style: TextStyle(fontSize: 12)),
                                      ),
                                    ),
                                  TextButton(
                                    onPressed: () {
                                      _proxyEngine.toggleBlockClient(c.ip);
                                      setModalState(() {});
                                    },
                                    child: Text(
                                      c.isBlocked ? 'آزاد کردن' : 'مسدود',
                                      style: TextStyle(
                                        color: c.isBlocked
                                            ? TunSpotColors.successGreen
                                            : TunSpotColors.dangerRed,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showSenderSettingsSheet() {
    final running = _proxyEngine.isRunning;
    showModalBottomSheet(
      context: context,
      backgroundColor: TunSpotColors.bgNavy,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Directionality(
              textDirection: TextDirection.rtl,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  16,
                  20,
                  MediaQuery.of(ctx).viewInsets.bottom + 24,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(child: _buildSheetHandle()),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'تنظیمات اشتراک‌گذاری',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => _copyText(
                                _proxyEngine.pacUrl, 'لینک PAC آیفون'),
                            icon: const Icon(Icons.apple, size: 17),
                            label: const Text('کپی لینک آیفون'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        value: _selectedHostIp,
                        dropdownColor: TunSpotColors.bgDark,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13.5),
                        decoration: _inputDecoration('کارت شبکه هات‌اسپات'),
                        items: _detectedAddresses
                            .map((a) => DropdownMenuItem(
                                  value: a.ip,
                                  child: Text('${a.label} (${a.ip})'),
                                ))
                            .toList(),
                        onChanged: running
                            ? null
                            : (v) {
                                if (v != null) {
                                  setState(() => _selectedHostIp = v);
                                  setModalState(() {});
                                }
                              },
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _httpPortCtrl,
                              enabled: !running,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(color: Colors.white),
                              decoration: _inputDecoration('پورت HTTP'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _socksPortCtrl,
                              enabled: !running,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(color: Colors.white),
                              decoration: _inputDecoration('پورت SOCKS5'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _senderPinCtrl,
                              enabled: !running,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(color: Colors.white),
                              decoration:
                                  _inputDecoration('رمز PIN (اختیاری)'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _dataLimitMbCtrl,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(color: Colors.white),
                              decoration: _inputDecoration('سقف حجم (MB)'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeColor: TunSpotColors.accentOrange,
                        title: const Text(
                          'تایید دستی دستگاه‌های جدید',
                          style: TextStyle(color: Colors.white, fontSize: 13.5),
                        ),
                        value: _requireManualApproval,
                        onChanged: (val) {
                          setState(() {
                            _requireManualApproval = val;
                            _proxyEngine.requireManualApproval = val;
                          });
                          setModalState(() {});
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showReceiverTargetSheet() {
    final hosts = _lanDiscovery.discoveredHosts.values.toList();
    showModalBottomSheet(
      context: context,
      backgroundColor: TunSpotColors.bgNavy,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              16,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: _buildSheetHandle()),
                const Text(
                  'آدرس دستگاه فرستنده',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (hosts.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ...hosts.map((h) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.wifi_tethering,
                            color: TunSpotColors.accentOrange),
                        title: Text(h.deviceName,
                            style: const TextStyle(color: Colors.white)),
                        subtitle: Text('${h.host}:${h.httpPort}',
                            style: const TextStyle(
                                color: TunSpotColors.accentCyan,
                                fontFamily: 'monospace')),
                        trailing: FilledButton(
                          onPressed: () {
                            setState(() {
                              _clientHostCtrl.text = h.host;
                              _clientPortCtrl.text = h.httpPort.toString();
                            });
                            Navigator.pop(ctx);
                          },
                          child: const Text('انتخاب'),
                        ),
                      )),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _clientHostCtrl,
                        style: const TextStyle(
                            color: Colors.white, fontFamily: 'monospace'),
                        decoration: _inputDecoration('IP فرستنده'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _clientPortCtrl,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(
                            color: Colors.white, fontFamily: 'monospace'),
                        decoration: _inputDecoration('پورت'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _clientPinCtrl,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(
                            color: Colors.white, fontFamily: 'monospace'),
                        decoration: _inputDecoration('PIN'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      setState(() {});
                      Navigator.pop(ctx);
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: TunSpotColors.accentOrange,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    child: const Text('ذخیره'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showQrScannerSheet() {
    final qrInputCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      backgroundColor: TunSpotColors.bgNavy,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              16,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildSheetHandle(),
                const Text(
                  'اتصال سریع با لینک یا کد QR',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: qrInputCtrl,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                      color: Colors.white, fontFamily: 'monospace'),
                  decoration:
                      _inputDecoration('tunspot://192.168.43.1:10808'),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final data =
                              await Clipboard.getData(Clipboard.kTextPlain);
                          final txt = data?.text?.trim() ?? '';
                          if (txt.isNotEmpty) qrInputCtrl.text = txt;
                        },
                        icon: const Icon(Icons.content_paste, size: 17),
                        label: const Text('جای‌گذاری'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          final parsed =
                              QrPairingHelper.parse(qrInputCtrl.text);
                          if (parsed == null) {
                            _showSnack('کد نامعتبر است', isError: true);
                            return;
                          }
                          setState(() {
                            _clientHostCtrl.text = parsed.host;
                            _clientPortCtrl.text = parsed.httpPort.toString();
                            if (parsed.pin.isNotEmpty) {
                              _clientPinCtrl.text = parsed.pin;
                            }
                          });
                          Navigator.pop(ctx);
                          _toggleClientConnection();
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: TunSpotColors.accentOrange,
                        ),
                        icon: const Icon(Icons.bolt, size: 18),
                        label: const Text('اتصال'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showGuideAndLogsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: TunSpotColors.bgNavy,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: _buildSheetHandle()),
                const Text(
                  'راهنمای کوتاه',
                  style: TextStyle(
                    color: TunSpotColors.accentOrange,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  '• دستگاه اول (دارای VPN): گزینه «VPN بدهم» را بزنید و دکمه وسط را روشن کنید.\n'
                  '• دستگاه دوم (ویندوز/اندروید): به هات‌اسپات وصل شوید، «VPN بگیرم» را بزنید و دکمه وسط را لمس کنید.\n'
                  '• آیفون (iOS): در تنظیمات Wi-Fi > Configure Proxy > Automatic آدرس PAC را وارد کنید.',
                  style: TextStyle(
                    color: TunSpotColors.textSecondary,
                    fontSize: 13,
                    height: 1.65,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  height: 130,
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: _proxyEngine.logs.isEmpty
                      ? const Center(
                          child: Text(
                            'گزارشی ثبت نشده است',
                            style:
                                TextStyle(color: Colors.white30, fontSize: 12),
                          ),
                        )
                      : ListView.builder(
                          itemCount: _proxyEngine.logs.length,
                          itemBuilder: (_, idx) => Text(
                            _proxyEngine.logs[idx],
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              color: Colors.greenAccent,
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showQrModal() {
    showDialog(
      context: context,
      builder: (ctx) {
        return Dialog(
          backgroundColor: Colors.transparent,
          child: GlassCard(
            borderColor: TunSpotColors.accentCyan.withOpacity(0.45),
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'اسکن برای اتصال سریع',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: QrImageView(
                    data: _proxyEngine.pairingUri,
                    version: QrVersions.auto,
                    size: 195,
                  ),
                ),
                const SizedBox(height: 14),
                SelectableText(
                  '${_proxyEngine.displayHost}:${_proxyEngine.httpPort}',
                  style: const TextStyle(
                    color: TunSpotColors.accentOrange,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () =>
                          _copyText(_proxyEngine.pacUrl, 'لینک PAC آیفون'),
                      icon: const Icon(Icons.apple, size: 17),
                      label: const Text('لینک آیفون'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx),
                      style: FilledButton.styleFrom(
                        backgroundColor: TunSpotColors.accentOrange,
                      ),
                      child: const Text('بستن'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ===========================================================================
  // WINDOWS COMPACT MINI-TRAY MODE
  // ===========================================================================
  Widget _buildMiniTrayView() {
    final running = _proxyEngine.isRunning;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: GlassCard(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              Icons.shield_rounded,
              color: (running || _isClientConnected)
                  ? TunSpotColors.successGreen
                  : TunSpotColors.accentOrange,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                running
                    ? '⬇ ${formatBytes(_proxyEngine.downloadSpeedBps)}/s  ⬆ ${formatBytes(_proxyEngine.uploadSpeedBps)}/s'
                    : (_isClientConnected ? 'متصل به VPN' : 'TunSpot آماده'),
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
            IconButton(
              onPressed: () => setState(() => _isMiniTrayMode = false),
              icon: const Icon(Icons.open_in_full_rounded,
                  color: TunSpotColors.accentCyan, size: 19),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // SMALL REUSABLE UI HELPERS
  // ===========================================================================
  Widget _buildSmallSegment({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? TunSpotColors.accentOrange : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : TunSpotColors.textSecondary,
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildBottomPillButton({
    required IconData icon,
    required String label,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: GlassCard(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        borderRadius: 16,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: accent, size: 18),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSheetHandle() {
    return Container(
      width: 40,
      height: 4,
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white24,
        borderRadius: BorderRadius.circular(99),
      ),
    );
  }

  Widget _buildGlowOrb({required Color color, required double size}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [color, Colors.transparent]),
      ),
    );
  }

  InputDecoration _inputDecoration(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(
        color: TunSpotColors.textSecondary,
        fontSize: 12,
      ),
      filled: true,
      fillColor: Colors.black26,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Colors.white12),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: TunSpotColors.accentCyan),
      ),
    );
  }
}
