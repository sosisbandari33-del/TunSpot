class TunSpotPairingConfig {
  final String host;
  final int httpPort;
  final int socksPort;
  final String pin;

  const TunSpotPairingConfig({
    required this.host,
    required this.httpPort,
    required this.socksPort,
    this.pin = '',
  });

  String toUri() {
    final pinParam = pin.isNotEmpty ? '&pin=$pin' : '';
    return 'tunspot://$host:$httpPort?socks=$socksPort$pinParam';
  }
}

class QrPairingHelper {
  /// Parses a TunSpot QR URI (`tunspot://192.168.43.1:10808?socks=10809&pin=1234`),
  /// a PAC URL (`http://192.168.43.1:10808/proxy.pac`), or a raw `IP:PORT` string.
  static TunSpotPairingConfig? parse(String rawInput) {
    final input = rawInput.trim();
    if (input.isEmpty) return null;

    // 1. Check tunspot:// or http:// URI
    if (input.startsWith('tunspot://') ||
        input.startsWith('http://') ||
        input.startsWith('https://')) {
      final uri = Uri.tryParse(input);
      if (uri != null && uri.host.isNotEmpty) {
        final httpPort = uri.hasPort ? uri.port : 10808;
        final socksPort =
            int.tryParse(uri.queryParameters['socks'] ?? '') ?? (httpPort + 1);
        final pin = uri.queryParameters['pin'] ?? '';
        return TunSpotPairingConfig(
          host: uri.host,
          httpPort: httpPort,
          socksPort: socksPort,
          pin: pin,
        );
      }
    }

    // 2. Check raw IP:PORT or IP:PORT#PIN
    final pinSplit = input.split('#');
    final hostPortPart = pinSplit[0].trim();
    final pin = pinSplit.length > 1 ? pinSplit[1].trim() : '';

    final parts = hostPortPart.split(':');
    if (parts.isNotEmpty && _looksLikeIpOrHost(parts[0])) {
      final host = parts[0].trim();
      final httpPort =
          parts.length > 1 ? (int.tryParse(parts[1].trim()) ?? 10808) : 10808;
      return TunSpotPairingConfig(
        host: host,
        httpPort: httpPort,
        socksPort: httpPort + 1,
        pin: pin,
      );
    }

    return null;
  }

  /// Generates a short human-friendly Pairing Code (e.g. "43.1-10808" or with PIN)
  static String generateQuickCode({
    required String host,
    required int httpPort,
    String pin = '',
  }) {
    if (pin.isNotEmpty) {
      return '$host:$httpPort#$pin';
    }
    return '$host:$httpPort';
  }

  static bool _looksLikeIpOrHost(String s) {
    final ipRegex = RegExp(r'^(\d{1,3}\.){3}\d{1,3}$');
    return ipRegex.hasMatch(s) || s == 'localhost';
  }
}
