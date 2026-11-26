import 'dart:async';
import 'dart:convert';
import 'dart:io';

class DiscoveredTunSpotHost {
  final String host;
  final int httpPort;
  final int socksPort;
  final String deviceName;
  final bool pinRequired;
  DateTime lastSeen;

  DiscoveredTunSpotHost({
    required this.host,
    required this.httpPort,
    required this.socksPort,
    required this.deviceName,
    this.pinRequired = false,
    required this.lastSeen,
  });

  String get key => '$host:$httpPort';
}

class LanDiscoveryService {
  static const int discoveryUdpPort = 45890;

  RawDatagramSocket? _broadcasterSocket;
  RawDatagramSocket? _listenerSocket;
  Timer? _broadcastTimer;
  Timer? _probeTimer;

  final Map<String, DiscoveredTunSpotHost> discoveredHosts = {};
  final void Function()? onHostsUpdated;

  LanDiscoveryService({this.onHostsUpdated});

  /// Starts broadcasting this Sender device's hotspot proxy details over UDP.
  Future<void> startBroadcasting({
    required String hostIp,
    required int httpPort,
    required int socksPort,
    bool pinRequired = false,
  }) async {
    stopBroadcasting();

    try {
      _broadcasterSocket =
          await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _broadcasterSocket!.broadcastEnabled = true;

      final payload = utf8.encode(jsonEncode({
        'app': 'TunSpot',
        'host': hostIp,
        'httpPort': httpPort,
        'socksPort': socksPort,
        'pinRequired': pinRequired,
        'deviceName': Platform.localHostname,
      }));

      final subnetBroadcast = _computeSubnetBroadcast(hostIp);

      void sendBeacon() {
        try {
          _broadcasterSocket?.send(
            payload,
            InternetAddress('255.255.255.255'),
            discoveryUdpPort,
          );
          if (subnetBroadcast != null) {
            _broadcasterSocket?.send(
              payload,
              InternetAddress(subnetBroadcast),
              discoveryUdpPort,
            );
          }
        } catch (_) {}
      }

      sendBeacon();
      _broadcastTimer =
          Timer.periodic(const Duration(seconds: 2), (_) => sendBeacon());
    } catch (_) {}
  }

  void stopBroadcasting() {
    _broadcastTimer?.cancel();
    _broadcastTimer = null;
    _broadcasterSocket?.close();
    _broadcasterSocket = null;
  }

  /// Starts listening for TunSpot Senders via UDP broadcast AND active gateway probing.
  Future<void> startListening({int defaultHttpPort = 10808}) async {
    stopListening();

    try {
      _listenerSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryUdpPort,
        reuseAddress: true,
      );
      _listenerSocket!.broadcastEnabled = true;

      _listenerSocket!.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final dg = _listenerSocket?.receive();
          if (dg == null) return;
          try {
            final data =
                jsonDecode(utf8.decode(dg.data, allowMalformed: true));
            if (data is Map && data['app'] == 'TunSpot') {
              final host = (data['host'] ?? dg.address.address).toString();
              final httpPort =
                  int.tryParse(data['httpPort'].toString()) ?? defaultHttpPort;
              final socksPort =
                  int.tryParse(data['socksPort'].toString()) ?? 10809;
              final deviceName =
                  (data['deviceName'] ?? 'TunSpot Host').toString();
              final pinRequired = data['pinRequired'] == true;

              _registerHost(
                host: host,
                httpPort: httpPort,
                socksPort: socksPort,
                deviceName: deviceName,
                pinRequired: pinRequired,
              );
            }
          } catch (_) {}
        }
      });
    } catch (_) {}

    _probeCommonHotspotGateways(defaultHttpPort);
    _probeTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => _probeCommonHotspotGateways(defaultHttpPort),
    );
  }

  void stopListening() {
    _probeTimer?.cancel();
    _probeTimer = null;
    _listenerSocket?.close();
    _listenerSocket = null;
  }

  Future<void> _probeCommonHotspotGateways(int port) async {
    final candidates = <String>{
      '192.168.43.1',
      '192.168.49.1',
      '192.168.137.1',
      '172.20.10.1',
    };

    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4) {
            candidates.add('${parts[0]}.${parts[1]}.${parts[2]}.1');
          }
        }
      }
    } catch (_) {}

    for (final ip in candidates) {
      _probeSingleHost(ip, port);
    }
  }

  Future<void> _probeSingleHost(String ip, int port) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 900);
    try {
      final req =
          await client.getUrl(Uri.parse('http://$ip:$port/tunspot-ping'));
      final resp = await req.close().timeout(const Duration(milliseconds: 900));
      if (resp.statusCode == 200) {
        final body = await resp.transform(utf8.decoder).join();
        final data = jsonDecode(body);
        if (data is Map && data['app'] == 'TunSpot') {
          _registerHost(
            host: ip,
            httpPort: int.tryParse(data['httpPort'].toString()) ?? port,
            socksPort: int.tryParse(data['socksPort'].toString()) ?? 10809,
            deviceName: 'هات‌اسپات متصل ($ip)',
            pinRequired: data['pinRequired'] == true,
          );
        }
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  void _registerHost({
    required String host,
    required int httpPort,
    required int socksPort,
    required String deviceName,
    bool pinRequired = false,
  }) {
    final item = DiscoveredTunSpotHost(
      host: host,
      httpPort: httpPort,
      socksPort: socksPort,
      deviceName: deviceName,
      pinRequired: pinRequired,
      lastSeen: DateTime.now(),
    );
    discoveredHosts[item.key] = item;
    onHostsUpdated?.call();
  }

  String? _computeSubnetBroadcast(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return null;
    return '${parts[0]}.${parts[1]}.${parts[2]}.255';
  }
}
