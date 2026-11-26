import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../core/lan_discovery.dart';
import '../../core/network_detector.dart';
import '../../core/platform_bridge.dart';
import '../../core/proxy_engine.dart';
import '../widgets/glass_card.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedTabIndex = 0;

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

  // Receiver (Client) controllers
  final TextEditingController _clientHostCtrl =
      TextEditingController(text: '192.168.43.1');
  final TextEditingController _clientPortCtrl =
      TextEditingController(text: '10808');
  bool _isClientConnected = false;
  bool _isTestingTunnel = false;
  ProxyTestResult? _lastTestResult;

  @override
  void initState() {
    super.initState();
    _proxyEngine = ProxyEngine(
      onStateChanged: () {
        if (mounted) setState(() {});
      },
    );
    _lanDiscovery = LanDiscoveryService(
      onHostsUpdated: () {
        if (mounted) setState(() {});
      },
    );
    _refreshNetworkInterfaces();
    _lanDiscovery.startListening();
  }

  @override
  void dispose() {
    _proxyEngine.stop();
    _lanDiscovery.stopBroadcasting();
    _lanDiscovery.stopListening();
    _httpPortCtrl.dispose();
    _socksPortCtrl.dispose();
    _dataLimitMbCtrl.dispose();
    _clientHostCtrl.dispose();
    _clientPortCtrl.dispose();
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

  Future<void> _toggleSenderServer() async {
    if (_proxyEngine.isRunning) {
      await _proxyEngine.stop();
      _lanDiscovery.stopBroadcasting();
      await PlatformBridge.stopAndroidForegroundService();
      if (mounted) {
        _showSnack('اشتراک‌گذاری VPN هات‌اسپات متوقف شد.');
      }
      return;
    }

    await _refreshNetworkInterfaces();
    final httpPort = int.tryParse(_httpPortCtrl.text.trim()) ?? 10808;
    final socksPort = int.tryParse(_socksPortCtrl.text.trim()) ?? 10809;
    final limitMb = int.tryParse(_dataLimitMbCtrl.text.trim()) ?? 0;
    _proxyEngine.dataLimitBytes = limitMb > 0 ? limitMb * 1024 * 1024 : 0;

    try {
      await _proxyEngine.start(
        displayHost: _selectedHostIp,
        httpPort: httpPort,
        socksPort: socksPort,
      );
      await _lanDiscovery.startBroadcasting(
        hostIp: _selectedHostIp,
        httpPort: httpPort,
        socksPort: socksPort,
      );
      await PlatformBridge.startAndroidForegroundService(
        host: _selectedHostIp,
        port: httpPort,
      );
      if (mounted) {
        _showSnack(
            'هات‌اسپات VPN فعال شد! دستگاه‌های دیگر می‌توانند به $_selectedHostIp:$httpPort متصل شوند.');
      }
    } catch (e) {
      if (mounted) {
        _showSnack('خطا در راه‌اندازی سرور پروکسی: $e', isError: true);
      }
    }
  }

  Future<void> _toggleClientConnection() async {
    final host = _clientHostCtrl.text.trim();
    final port = int.tryParse(_clientPortCtrl.text.trim()) ?? 10808;

    if (_isClientConnected) {
      if (Platform.isWindows) {
        await PlatformBridge.clearWindowsSystemProxy();
      } else if (Platform.isAndroid) {
        await PlatformBridge.stopAndroidClientVpn();
      }
      setState(() {
        _isClientConnected = false;
      });
      _showSnack('اتصال از هات‌اسپات VPN قطع شد و تنظیمات به حالت عادی برگشت.');
      return;
    }

    if (host.isEmpty) {
      _showSnack('لطفاً آدرس IP دستگاه فرستنده را وارد کنید.', isError: true);
      return;
    }

    if (Platform.isWindows) {
      final ok = await PlatformBridge.setWindowsSystemProxy(
        host: host,
        port: port,
      );
      setState(() {
        _isClientConnected = ok;
      });
      if (ok) {
        _showSnack(
            'پروکسی سیستمی ویندوز روی $host:$port فعال شد! اکنون ترافیک ویندوز از VPN گوشی عبور می‌کند.');
        _runTunnelTest();
      } else {
        _showSnack('خطا در تنظیم پروکسی ویندوز.', isError: true);
      }
    } else if (Platform.isAndroid) {
      final ok = await PlatformBridge.startAndroidClientVpn(
        host: host,
        httpPort: port,
        socksPort: port + 1,
      );
      setState(() {
        _isClientConnected = ok;
      });
      _showSnack('حالت گیرنده روی $host:$port فعال شد. در حال تست تونل...');
      _runTunnelTest();
    } else {
      // iOS / macOS / Linux
      final pacUrl = 'http://$host:$port/proxy.pac';
      await Clipboard.setData(ClipboardData(text: pacUrl));
      setState(() {
        _isClientConnected = true;
      });
      _showSnack(
          'لینک تنظیم خودکار آیفون ($pacUrl) کپی شد! در تنظیمات وای‌فای > Configure Proxy > Automatic قرار دهید.');
      _runTunnelTest();
    }
  }

  Future<void> _runTunnelTest() async {
    final host = _clientHostCtrl.text.trim();
    final port = int.tryParse(_clientPortCtrl.text.trim()) ?? 10808;
    setState(() {
      _isTestingTunnel = true;
    });

    final result = await PlatformBridge.testProxyTunnel(
      proxyHost: host,
      proxyPort: port,
    );

    if (!mounted) return;
    setState(() {
      _isTestingTunnel = false;
      _lastTestResult = result;
    });
  }

  void _copyText(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    _showSnack('$label در حافظه کپی شد!');
  }

  void _showSnack(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor:
            isError ? TunSpotColors.dangerRed : TunSpotColors.bgNavy,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        content: Text(
          msg,
          style: const TextStyle(color: Colors.white, fontSize: 13.5),
          textDirection: TextDirection.rtl,
        ),
      ),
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
                  'اسکن برای اتصال سریع به TunSpot',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'دستگاه دوم را به وای‌فای هات‌اسپات وصل کنید و این کد را اسکن کنید',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: TunSpotColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: QrImageView(
                    data: _proxyEngine.pairingUri,
                    version: QrVersions.auto,
                    size: 210,
                  ),
                ),
                const SizedBox(height: 16),
                SelectableText(
                  '${_proxyEngine.displayHost}:${_proxyEngine.httpPort}',
                  style: const TextStyle(
                    color: TunSpotColors.accentOrange,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  'PAC: ${_proxyEngine.pacUrl}',
                  style: const TextStyle(
                    color: TunSpotColors.accentCyan,
                    fontSize: 12.5,
                    fontFamily: 'monospace',
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: TunSpotColors.accentOrange,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.check),
                  label: const Text('بستن'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: TunSpotColors.bgDark,
        body: Stack(
          children: [
            // Glowing 3D Glassmorphism Ambient Orbs
            Positioned(
              top: -90,
              right: -70,
              child: _buildGlowOrb(
                color: TunSpotColors.accentOrange.withOpacity(0.28),
                size: 290,
              ),
            ),
            Positioned(
              bottom: -100,
              left: -80,
              child: _buildGlowOrb(
                color: TunSpotColors.accentCyan.withOpacity(0.24),
                size: 320,
              ),
            ),
            Positioned(
              top: 260,
              left: -60,
              child: _buildGlowOrb(
                color: TunSpotColors.accentBlue.withOpacity(0.18),
                size: 240,
              ),
            ),

            // Main Content
            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 920),
                  child: Column(
                    children: [
                      _buildTopHeader(),
                      _buildNavigationPills(),
                      Expanded(
                        child: IndexedStack(
                          index: _selectedTabIndex,
                          children: [
                            _buildSenderTab(),
                            _buildReceiverTab(),
                            _buildGuideAndLogsTab(),
                          ],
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

  Widget _buildGlowOrb({required Color color, required double size}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [color, Colors.transparent],
        ),
      ),
    );
  }

  Widget _buildTopHeader() {
    final isActive = _proxyEngine.isRunning || _isClientConnected;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: TunSpotColors.accentCyan.withOpacity(0.35),
                  blurRadius: 16,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.asset(
                'assets/images/logo.png',
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  color: TunSpotColors.bgNavy,
                  child: const Icon(
                    Icons.wifi_tethering,
                    color: TunSpotColors.accentOrange,
                    size: 30,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      'TunSpot',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: (isActive
                                ? TunSpotColors.successGreen
                                : Colors.white)
                            .withOpacity(0.14),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: isActive
                              ? TunSpotColors.successGreen
                              : Colors.white24,
                        ),
                      ),
                      child: Text(
                        isActive ? '● فعال (Active)' : '○ آماده اتصال',
                        style: TextStyle(
                          color: isActive
                              ? TunSpotColors.successGreen
                              : TunSpotColors.textSecondary,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                const Text(
                  'اشتراک‌گذاری اینترنت VPN از طریق هات‌اسپات (اندروید، آیفون و ویندوز)',
                  style: TextStyle(
                    color: TunSpotColors.textSecondary,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _refreshNetworkInterfaces,
            tooltip: 'بروزرسانی کارت‌های شبکه',
            icon: const Icon(Icons.refresh, color: TunSpotColors.accentCyan),
          ),
        ],
      ),
    );
  }

  Widget _buildNavigationPills() {
    final tabs = [
      (Icons.wifi_tethering, 'فرستنده (Share VPN)'),
      (Icons.phonelink_setup, 'گیرنده (Connect)'),
      (Icons.menu_book_rounded, 'راهنما و گزارش‌ها'),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: GlassCard(
        padding: const EdgeInsets.all(6),
        borderRadius: 18,
        child: Row(
          children: List.generate(tabs.length, (index) {
            final isSelected = _selectedTabIndex == index;
            return Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _selectedTabIndex = index),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: isSelected
                        ? const LinearGradient(
                            colors: [
                              TunSpotColors.accentOrange,
                              Color(0xFFE05300),
                            ],
                          )
                        : null,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        tabs[index].$1,
                        size: 18,
                        color: isSelected
                            ? Colors.white
                            : TunSpotColors.textSecondary,
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          tabs[index].$2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isSelected
                                ? Colors.white
                                : TunSpotColors.textSecondary,
                            fontWeight:
                                isSelected ? FontWeight.bold : FontWeight.w500,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  // ===========================================================================
  // TAB 1: SENDER (SHARE VPN OVER HOTSPOT)
  // ===========================================================================
  Widget _buildSenderTab() {
    final running = _proxyEngine.isRunning;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        // Main Power Hero Card
        GlassCard(
          borderColor: running
              ? TunSpotColors.accentOrange.withOpacity(0.6)
              : TunSpotColors.accentCyan.withOpacity(0.25),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          running
                              ? 'هات‌اسپات VPN شما روشن و در حال اشتراک است'
                              : 'اشتراک‌گذاری VPN روی هات‌اسپات',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          running
                              ? 'تمام دستگاه‌های متصل به وای‌فای هات‌اسپات می‌توانند از تونل VPN شما عبور کنند.'
                              : '۱. ابتدا VPN و هات‌اسپات دستگاه خود را روشن کنید.\n۲. دکمه مقابل را بزنید تا موتور پروکسی TunSpot فعال شود.',
                          style: const TextStyle(
                            color: TunSpotColors.textSecondary,
                            fontSize: 13,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  GestureDetector(
                    onTap: _toggleSenderServer,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 280),
                      width: 86,
                      height: 86,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: running
                              ? [
                                  TunSpotColors.accentOrange,
                                  const Color(0xFFD9381E),
                                ]
                              : [
                                  TunSpotColors.accentCyan,
                                  TunSpotColors.accentBlue,
                                ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (running
                                    ? TunSpotColors.accentOrange
                                    : TunSpotColors.accentCyan)
                                .withOpacity(0.45),
                            blurRadius: 24,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: Icon(
                        running
                            ? Icons.power_settings_new
                            : Icons.wifi_tethering,
                        color: Colors.white,
                        size: 40,
                      ),
                    ),
                  ),
                ],
              ),
              if (running) ...[
                const SizedBox(height: 18),
                const Divider(color: Colors.white12),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    _buildActionChip(
                      icon: Icons.qr_code_2,
                      label: 'نمایش QR Code اتصال',
                      color: TunSpotColors.accentOrange,
                      onTap: _showQrModal,
                    ),
                    _buildActionChip(
                      icon: Icons.copy,
                      label:
                          'کپی آدرس (${_proxyEngine.displayHost}:${_proxyEngine.httpPort})',
                      color: TunSpotColors.accentCyan,
                      onTap: () => _copyText(
                        '${_proxyEngine.displayHost}:${_proxyEngine.httpPort}',
                        'آدرس IP و پورت پروکسی',
                      ),
                    ),
                    _buildActionChip(
                      icon: Icons.apple,
                      label: 'کپی لینک اتوماتیک آیفون (PAC)',
                      color: Colors.white,
                      onTap: () => _copyText(
                        _proxyEngine.pacUrl,
                        'لینک تنظیم خودکار PAC آیفون و ویندوز',
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Live Speed & Traffic Metrics Grid
        Row(
          children: [
            Expanded(
              child: _buildMetricCard(
                title: 'سرعت دانلود',
                value: '${formatBytes(_proxyEngine.downloadSpeedBps)}/s',
                subtitle:
                    'مجموع: ${formatBytes(_proxyEngine.totalBytesDownloaded)}',
                icon: Icons.download_rounded,
                accent: TunSpotColors.accentCyan,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildMetricCard(
                title: 'سرعت آپلود',
                value: '${formatBytes(_proxyEngine.uploadSpeedBps)}/s',
                subtitle:
                    'مجموع: ${formatBytes(_proxyEngine.totalBytesUploaded)}',
                icon: Icons.upload_rounded,
                accent: TunSpotColors.accentOrange,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildMetricCard(
                title: 'دستگاه‌های متصل',
                value: '${_proxyEngine.activeClientsCount} دستگاه',
                subtitle:
                    '${_proxyEngine.totalActiveConnections} اتصال همزمان',
                icon: Icons.devices_rounded,
                accent: TunSpotColors.successGreen,
              ),
            ),
          ],
        ),

        const SizedBox(height: 14),

        // Hotspot Network & Port Configuration Card
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.tune, color: TunSpotColors.accentCyan, size: 20),
                  SizedBox(width: 8),
                  Text(
                    'تنظیمات شبکه هات‌اسپات و پورت‌ها',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                value: _selectedHostIp,
                dropdownColor: TunSpotColors.bgNavy,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: _inputDecoration('آدرس IP هات‌اسپات (تشخیص خودکار)'),
                items: _detectedAddresses
                    .map(
                      (addr) => DropdownMenuItem<String>(
                        value: addr.ip,
                        child: Text('${addr.label} — ${addr.ip}'),
                      ),
                    )
                    .toList(),
                onChanged: running
                    ? null
                    : (val) {
                        if (val != null) {
                          setState(() => _selectedHostIp = val);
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
                      decoration: _inputDecoration('پورت HTTP / PAC'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _socksPortCtrl,
                      enabled: !running,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(color: Colors.white),
                      decoration: _inputDecoration('پورت SOCKS5'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _dataLimitMbCtrl,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(color: Colors.white),
                      decoration: _inputDecoration('سقف حجم (MB - ۰=نامحدود)'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Connected Devices Management Card
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.people_alt_rounded,
                          color: TunSpotColors.accentOrange, size: 20),
                      SizedBox(width: 8),
                      Text(
                        'مدیریت دستگاه‌های متصل به هات‌اسپات شما',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  if (_proxyEngine.clients.isNotEmpty)
                    TextButton.icon(
                      onPressed: _proxyEngine.resetStats,
                      icon: const Icon(Icons.restart_alt, size: 16),
                      label: const Text('صفر کردن آمار'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (_proxyEngine.clients.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: Text(
                      'هنوز دستگاهی ترافیک ارسال نکرده است. پس از اتصال گوشی دوم یا لپ‌تاپ، لیست آن‌ها اینجا نمایش داده می‌شود.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: TunSpotColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  ),
                )
              else
                ..._proxyEngine.clients.values.map((client) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.05),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: client.isBlocked
                            ? TunSpotColors.dangerRed.withOpacity(0.5)
                            : Colors.white12,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          client.isBlocked
                              ? Icons.block
                              : Icons.phone_android_rounded,
                          color: client.isBlocked
                              ? TunSpotColors.dangerRed
                              : TunSpotColors.accentCyan,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                client.ip,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontFamily: 'monospace',
                                ),
                              ),
                              Text(
                                'دانلود: ${formatBytes(client.bytesDownloaded)} | آپلود: ${formatBytes(client.bytesUploaded)} | اتصالات فعال: ${client.activeConnections}',
                                style: const TextStyle(
                                  color: TunSpotColors.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        FilledButton.tonal(
                          onPressed: () =>
                              _proxyEngine.toggleBlockClient(client.ip),
                          style: FilledButton.styleFrom(
                            backgroundColor: client.isBlocked
                                ? TunSpotColors.successGreen.withOpacity(0.2)
                                : TunSpotColors.dangerRed.withOpacity(0.2),
                          ),
                          child: Text(
                            client.isBlocked ? 'رفع مسدودی' : 'قطع دسترسی',
                            style: TextStyle(
                              color: client.isBlocked
                                  ? TunSpotColors.successGreen
                                  : TunSpotColors.dangerRed,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // TAB 2: RECEIVER (CONNECT TO HOTSPOT VPN)
  // ===========================================================================
  Widget _buildReceiverTab() {
    final hosts = _lanDiscovery.discoveredHosts.values.toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        // Auto-Discovery Radar Card
        GlassCard(
          borderColor: TunSpotColors.accentCyan.withOpacity(0.4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.radar, color: TunSpotColors.accentCyan),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'رادار جستجوی خودکار هات‌اسپات TunSpot در شبکه',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _lanDiscovery.startListening(),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('جستجوی مجدد'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (hosts.isEmpty)
                const Text(
                  'در حال اسکن شبکه وای‌فای برای پیدا کردن دستگاه فرستنده... (یا آدرس IP را در کادر پایین وارد کنید)',
                  style: TextStyle(
                    color: TunSpotColors.textSecondary,
                    fontSize: 13,
                  ),
                )
              else
                ...hosts.map((h) {
                  return Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: TunSpotColors.accentCyan.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: TunSpotColors.accentCyan.withOpacity(0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.wifi_tethering,
                            color: TunSpotColors.accentOrange),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                h.deviceName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                'IP: ${h.host} | HTTP: ${h.httpPort} | SOCKS5: ${h.socksPort}',
                                style: const TextStyle(
                                  color: TunSpotColors.accentCyan,
                                  fontSize: 12.5,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ],
                          ),
                        ),
                        FilledButton(
                          onPressed: () {
                            setState(() {
                              _clientHostCtrl.text = h.host;
                              _clientPortCtrl.text = h.httpPort.toString();
                            });
                            _toggleClientConnection();
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: TunSpotColors.accentOrange,
                          ),
                          child: const Text('اتصال فوری'),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Manual / Direct Connection Card
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'اتصال به هات‌اسپات VPN (ویندوز، اندروید و آیفون)',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                Platform.isWindows
                    ? 'در نسخه ویندوز، با زدن دکمه زیر، پروکسی کل سیستم‌عامل ویندوز به صورت خودکار روی VPN گوشی تنظیم می‌شود.'
                    : 'آدرس IP و پورت نمایش داده شده روی گوشی فرستنده را وارد کنید تا تونل برقرار شود.',
                style: const TextStyle(
                  color: TunSpotColors.textSecondary,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _clientHostCtrl,
                      style: const TextStyle(
                          color: Colors.white, fontFamily: 'monospace'),
                      decoration:
                          _inputDecoration('آدرس IP فرستنده (مثلاً 192.168.43.1)'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _clientPortCtrl,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(
                          color: Colors.white, fontFamily: 'monospace'),
                      decoration: _inputDecoration('پورت (10808)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _toggleClientConnection,
                      style: FilledButton.styleFrom(
                        backgroundColor: _isClientConnected
                            ? TunSpotColors.dangerRed
                            : TunSpotColors.accentOrange,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: Icon(_isClientConnected
                          ? Icons.link_off
                          : Icons.bolt_rounded),
                      label: Text(
                        _isClientConnected
                            ? 'قطع اتصال از هات‌اسپات VPN'
                            : (Platform.isWindows
                                ? 'فعال‌سازی VPN روی کل ویندوز'
                                : 'اتصال به هات‌اسپات VPN'),
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: _isTestingTunnel ? null : _runTunnelTest,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: TunSpotColors.accentCyan,
                      side: const BorderSide(color: TunSpotColors.accentCyan),
                      padding: const EdgeInsets.symmetric(
                          vertical: 15, horizontal: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: _isTestingTunnel
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.network_check),
                    label: const Text('تست پینگ و IP'),
                  ),
                ],
              ),
            ],
          ),
        ),

        if (_lastTestResult != null) ...[
          const SizedBox(height: 14),
          GlassCard(
            borderColor: _lastTestResult!.success
                ? TunSpotColors.successGreen
                : TunSpotColors.dangerRed,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _lastTestResult!.success
                          ? Icons.verified_user_rounded
                          : Icons.error_outline,
                      color: _lastTestResult!.success
                          ? TunSpotColors.successGreen
                          : TunSpotColors.dangerRed,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _lastTestResult!.message,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_lastTestResult!.success) ...[
                  const SizedBox(height: 10),
                  Text(
                    '🌐 IP عمومی VPN: ${_lastTestResult!.publicIp}   |   🏳️ کشور: ${_lastTestResult!.country}   |   ⚡ پینگ: ${_lastTestResult!.latencyMs} ms',
                    style: const TextStyle(
                      color: TunSpotColors.accentCyan,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  // ===========================================================================
  // TAB 3: PLATFORM GUIDES & LIVE LOGS
  // ===========================================================================
  Widget _buildGuideAndLogsTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text(
                '📱 راهنمای اتصال در آیفون (iOS) و اندروید بدون برنامه',
                style: TextStyle(
                  color: TunSpotColors.accentOrange,
                  fontSize: 15.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              SizedBox(height: 8),
              Text(
                '۱. به وای‌فای هات‌اسپات گوشی فرستنده وصل شوید.\n'
                '۲. در آیفون وارد Settings > Wi-Fi شوید و روی آیکون (i) کنار نام وای‌فای بزنید.\n'
                '۳. در پایین صفحه گزینه Configure Proxy را روی Automatic بگذارید و آدرس PAC نمایش‌داده‌شده در تب فرستنده (مثلاً http://192.168.43.1:10808/proxy.pac) را وارد و Save کنید.\n'
                '۴. همچنین می‌توانید آدرس http://192.168.43.1:10808 را مستقیم در مرورگر سافاری یا کروم باز کنید!',
                style: TextStyle(
                  color: TunSpotColors.textSecondary,
                  fontSize: 13,
                  height: 1.65,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    '📟 گزارش لحظه‌ای سرور (Live Console Logs)',
                    style: TextStyle(
                      color: TunSpotColors.accentCyan,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _proxyEngine.logs.clear()),
                    child: const Text('پاک کردن'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                height: 220,
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.45),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: _proxyEngine.logs.isEmpty
                    ? const Center(
                        child: Text(
                          'هنوز گزارشی ثبت نشده است.',
                          style: TextStyle(color: Colors.white38),
                        ),
                      )
                    : ListView.builder(
                        itemCount: _proxyEngine.logs.length,
                        itemBuilder: (_, idx) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            _proxyEngine.logs[idx],
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              color: Colors.greenAccent,
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color accent,
  }) {
    return GlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 18),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: TunSpotColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16.5,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(
              color: accent.withOpacity(0.85),
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionChip({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: color.withOpacity(0.14),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withOpacity(0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 17),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(
        color: TunSpotColors.textSecondary,
        fontSize: 12.5,
      ),
      filled: true,
      fillColor: Colors.black.withOpacity(0.28),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: Colors.white12),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: TunSpotColors.accentCyan),
      ),
    );
  }
}
