import 'dart:io';

class DetectedNetworkAddress {
  final String interfaceName;
  final String ip;
  final String label;
  final int priority;

  const DetectedNetworkAddress({
    required this.interfaceName,
    required this.ip,
    required this.label,
    required this.priority,
  });
}

class NetworkDetector {
  /// Scans all active IPv4 network interfaces and ranks Hotspot / LAN IPs first.
  static Future<List<DetectedNetworkAddress>> detectHotspotAddresses() async {
    final results = <DetectedNetworkAddress>[];

    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );

      for (final iface in interfaces) {
        final nameLower = iface.name.toLowerCase();

        // Skip virtual VPN tun/tap adapters for the hotspot listener label
        // (Clients on Wi-Fi Hotspot connect to the phone's Wi-Fi/Hotspot IP)
        final isVpnAdapter = nameLower.contains('tun') ||
            nameLower.contains('tap') ||
            nameLower.contains('ppp') ||
            nameLower.contains('wireguard') ||
            nameLower.contains('wintun');

        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('127.') || ip.startsWith('169.254.')) continue;

          int priority = 50;
          String label = 'شبکه محلی (${iface.name})';

          if (ip.startsWith('192.168.43.')) {
            priority = 100;
            label = 'هات‌اسپات استاندارد اندروید ($ip)';
          } else if (ip.startsWith('192.168.49.')) {
            priority = 98;
            label = 'هات‌اسپات Wi-Fi Direct ($ip)';
          } else if (ip.startsWith('192.168.137.')) {
            priority = 97;
            label = 'هات‌اسپات ویندوز ($ip)';
          } else if (ip.startsWith('172.20.10.')) {
            priority = 96;
            label = 'هات‌اسپات آیفون / iOS ($ip)';
          } else if (nameLower.contains('ap') ||
              nameLower.contains('wlan') ||
              nameLower.contains('wi-fi') ||
              nameLower.contains('hotspot') ||
              nameLower.contains('swlan')) {
            priority = isVpnAdapter ? 20 : 88;
            label = 'وای‌فای / هات‌اسپات (${iface.name})';
          } else if (isVpnAdapter) {
            priority = 15;
            label = 'کارت شبکه VPN (${iface.name})';
          } else if (ip.startsWith('192.168.')) {
            priority = 80;
            label = 'شبکه محلی (${iface.name})';
          }

          results.add(
            DetectedNetworkAddress(
              interfaceName: iface.name,
              ip: ip,
              label: label,
              priority: priority,
            ),
          );
        }
      }
    } catch (_) {}

    results.sort((a, b) => b.priority.compareTo(a.priority));

    if (results.isEmpty) {
      results.add(
        const DetectedNetworkAddress(
          interfaceName: 'wlan0',
          ip: '192.168.43.1',
          label: 'هات‌اسپات پیش‌فرض (192.168.43.1)',
          priority: 100,
        ),
      );
    }

    return results;
  }
}
