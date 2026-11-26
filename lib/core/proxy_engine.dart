import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class ClientSessionInfo {
  final String ip;
  int bytesDownloaded = 0;
  int bytesUploaded = 0;
  int activeConnections = 0;
  bool isBlocked = false;
  bool isAuthorized = true;
  bool isPendingApproval = false;
  final DateTime firstSeen;
  DateTime lastActive;

  ClientSessionInfo({
    required this.ip,
    this.isAuthorized = true,
    this.isPendingApproval = false,
  })  : firstSeen = DateTime.now(),
        lastActive = DateTime.now();

  int get totalBytes => bytesDownloaded + bytesUploaded;
}

class ProxyEngine {
  ServerSocket? _httpServer;
  ServerSocket? _socksServer;
  Timer? _speedTimer;

  bool _isRunning = false;
  String _displayHost = '192.168.43.1';
  int _httpPort = 10808;
  int _socksPort = 10809;

  /// Module 12: Security — Optional 4-digit PIN & Manual Device Approval
  String securityPin = '';
  bool requireManualApproval = false;

  int totalBytesDownloaded = 0;
  int totalBytesUploaded = 0;
  int downloadSpeedBps = 0;
  int uploadSpeedBps = 0;
  int _lastDownloadedSnapshot = 0;
  int _lastUploadedSnapshot = 0;

  /// Optional data limit in bytes (0 = unlimited)
  int dataLimitBytes = 0;

  final Map<String, ClientSessionInfo> clients = {};
  final List<String> logs = [];

  final void Function()? onStateChanged;

  ProxyEngine({this.onStateChanged});

  bool get isRunning => _isRunning;
  String get displayHost => _displayHost;
  int get httpPort => _httpPort;
  int get socksPort => _socksPort;
  bool get isPinEnabled => securityPin.trim().isNotEmpty;

  int get activeClientsCount => clients.values
      .where((c) => !c.isBlocked && c.isAuthorized && !c.isPendingApproval)
      .length;

  int get pendingApprovalCount =>
      clients.values.where((c) => c.isPendingApproval).length;

  int get totalActiveConnections =>
      clients.values.fold(0, (sum, c) => sum + c.activeConnections);

  String get pacUrl => 'http://$_displayHost:$_httpPort/proxy.pac';
  String get portalUrl => 'http://$_displayHost:$_httpPort/';
  String get pairingUri {
    final pinQuery = isPinEnabled ? '&pin=${securityPin.trim()}' : '';
    return 'tunspot://$_displayHost:$_httpPort?socks=$_socksPort$pinQuery';
  }

  void addLog(String message) {
    final now = DateTime.now();
    final timeStr =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    logs.insert(0, '[$timeStr] $message');
    if (logs.length > 100) {
      logs.removeLast();
    }
    onStateChanged?.call();
  }

  Future<void> start({
    required String displayHost,
    int httpPort = 10808,
    int socksPort = 10809,
    String pin = '',
    bool manualApproval = false,
  }) async {
    if (_isRunning) {
      await stop();
    }

    _displayHost = displayHost;
    _httpPort = httpPort;
    _socksPort = socksPort;
    securityPin = pin.trim();
    requireManualApproval = manualApproval;

    try {
      _httpServer = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        _httpPort,
        shared: true,
      );
      _socksServer = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        _socksPort,
        shared: true,
      );

      _isRunning = true;
      _lastDownloadedSnapshot = totalBytesDownloaded;
      _lastUploadedSnapshot = totalBytesUploaded;

      _httpServer!.listen(
        _handleHttpClient,
        onError: (e) => addLog('HTTP Server error: $e'),
      );

      _socksServer!.listen(
        _handleSocksClient,
        onError: (e) => addLog('SOCKS5 Server error: $e'),
      );

      _speedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        downloadSpeedBps = totalBytesDownloaded - _lastDownloadedSnapshot;
        uploadSpeedBps = totalBytesUploaded - _lastUploadedSnapshot;
        _lastDownloadedSnapshot = totalBytesDownloaded;
        _lastUploadedSnapshot = totalBytesUploaded;

        if (dataLimitBytes > 0 &&
            (totalBytesDownloaded + totalBytesUploaded) >= dataLimitBytes) {
          addLog('Data limit reached! Stopping hotspot proxy...');
          stop();
          return;
        }
        onStateChanged?.call();
      });

      final secLabel = isPinEnabled
          ? ' [PIN Protected: $securityPin]'
          : (requireManualApproval ? ' [Manual Approval ON]' : '');
      addLog(
          'TunSpot started on $_displayHost (HTTP: $_httpPort, SOCKS5: $_socksPort)$secLabel');
      onStateChanged?.call();
    } catch (e) {
      addLog('Failed to start proxy server: $e');
      await stop();
      rethrow;
    }
  }

  Future<void> stop() async {
    _speedTimer?.cancel();
    _speedTimer = null;

    await _httpServer?.close();
    await _socksServer?.close();
    _httpServer = null;
    _socksServer = null;

    _isRunning = false;
    downloadSpeedBps = 0;
    uploadSpeedBps = 0;
    addLog('TunSpot proxy server stopped.');
    onStateChanged?.call();
  }

  void toggleBlockClient(String ip) {
    final client = clients[ip];
    if (client != null) {
      client.isBlocked = !client.isBlocked;
      if (!client.isBlocked) {
        client.isPendingApproval = false;
        client.isAuthorized = true;
      }
      addLog(
          client.isBlocked ? 'Blocked client $ip' : 'Unblocked client $ip');
      onStateChanged?.call();
    }
  }

  void approveClient(String ip) {
    final client = clients[ip];
    if (client != null) {
      client.isPendingApproval = false;
      client.isAuthorized = true;
      client.isBlocked = false;
      addLog('Approved client device: $ip');
      onStateChanged?.call();
    }
  }

  void resetStats() {
    totalBytesDownloaded = 0;
    totalBytesUploaded = 0;
    _lastDownloadedSnapshot = 0;
    _lastUploadedSnapshot = 0;
    downloadSpeedBps = 0;
    uploadSpeedBps = 0;
    clients.clear();
    onStateChanged?.call();
  }

  ClientSessionInfo _getOrCreateClient(String ip) {
    return clients.putIfAbsent(ip, () {
      final isLocal = ip == '127.0.0.1' || ip == _displayHost;
      final needsPin = isPinEnabled && !isLocal;
      final needsApproval = requireManualApproval && !isLocal;
      addLog(needsPin || needsApproval
          ? 'New device detected ($ip) — awaiting PIN/approval'
          : 'New device connected: $ip');
      return ClientSessionInfo(
        ip: ip,
        isAuthorized: !needsPin,
        isPendingApproval: needsApproval,
      );
    });
  }

  bool _isClientAllowed(ClientSessionInfo client) {
    if (client.isBlocked) return false;
    if (client.isPendingApproval) return false;
    if (isPinEnabled && !client.isAuthorized) return false;
    return true;
  }

  void _recordUpload(ClientSessionInfo client, int bytes) {
    client.bytesUploaded += bytes;
    client.lastActive = DateTime.now();
    totalBytesUploaded += bytes;
  }

  void _recordDownload(ClientSessionInfo client, int bytes) {
    client.bytesDownloaded += bytes;
    client.lastActive = DateTime.now();
    totalBytesDownloaded += bytes;
  }

  // ===========================================================================
  // HTTP CONNECT / HTTP Forward Proxy + PAC, Auth & Web Onboarding Server
  // ===========================================================================
  void _handleHttpClient(Socket clientSocket) {
    final clientIp = clientSocket.remoteAddress.address;
    final clientInfo = _getOrCreateClient(clientIp);

    if (clientInfo.isBlocked) {
      clientSocket.destroy();
      return;
    }

    clientInfo.activeConnections++;
    Socket? remoteSocket;
    StreamSubscription<Uint8List>? clientSub;
    final List<int> headerBuffer = [];
    bool headerParsed = false;

    void cleanup() {
      clientSub?.cancel();
      remoteSocket?.destroy();
      clientSocket.destroy();
      if (clientInfo.activeConnections > 0) {
        clientInfo.activeConnections--;
      }
    }

    clientSub = clientSocket.listen(
      (Uint8List data) async {
        if (clientInfo.isBlocked) {
          cleanup();
          return;
        }

        if (!headerParsed) {
          headerBuffer.addAll(data);
          final headerEndIndex = _findHeaderEnd(headerBuffer);
          if (headerEndIndex == -1) {
            if (headerBuffer.length > 16384) {
              cleanup();
            }
            return;
          }

          headerParsed = true;
          clientSub?.pause();

          final headerBytes = headerBuffer.sublist(0, headerEndIndex);
          final remainingBytes = headerBuffer.sublist(headerEndIndex);
          final headerStr = utf8.decode(headerBytes, allowMalformed: true);
          final lines = headerStr.split('\r\n');
          if (lines.isEmpty) {
            cleanup();
            return;
          }

          final firstLineParts = lines.first.split(' ');
          if (firstLineParts.length < 2) {
            cleanup();
            return;
          }

          final method = firstLineParts[0].toUpperCase();
          final target = firstLineParts[1];

          // Check if client sent X-TunSpot-Pin or Proxy-Authorization header
          if (isPinEnabled && !clientInfo.isAuthorized) {
            for (final line in lines) {
              final lower = line.toLowerCase();
              if (lower.startsWith('x-tunspot-pin:')) {
                final submittedPin = line.split(':').last.trim();
                if (submittedPin == securityPin) {
                  clientInfo.isAuthorized = true;
                  addLog('Client $clientIp authenticated via header PIN.');
                }
              }
            }
          }

          // Local web endpoints (/proxy.pac, /tunspot-ping, /tunspot-auth, /)
          // are always reachable so the client can authenticate or download PAC
          if (target.startsWith('/')) {
            await _handleLocalWebRequest(clientSocket, clientInfo, target);
            cleanup();
            return;
          }

          // Enforce PIN & Manual Approval before opening outbound tunnel
          if (!_isClientAllowed(clientInfo)) {
            final msg = clientInfo.isPendingApproval
                ? 'HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain; charset=utf-8\r\nConnection: close\r\n\r\nTunSpot: Waiting for host approval on sender device.'
                : 'HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm="TunSpot PIN"\r\nContent-Type: text/plain; charset=utf-8\r\nConnection: close\r\n\r\nTunSpot: PIN authentication required. Open http://$_displayHost:$_httpPort/ to enter PIN.';
            clientSocket.add(utf8.encode(msg));
            await clientSocket.flush();
            cleanup();
            return;
          }

          if (method == 'CONNECT') {
            final hostPort = target.split(':');
            final host = hostPort[0];
            final port =
                hostPort.length > 1 ? (int.tryParse(hostPort[1]) ?? 443) : 443;

            try {
              remoteSocket = await Socket.connect(
                host,
                port,
                timeout: const Duration(seconds: 10),
              );
              clientSocket.add(utf8.encode(
                  'HTTP/1.1 200 Connection Established\r\nProxy-Agent: TunSpot/2.0\r\n\r\n'));

              if (remainingBytes.isNotEmpty) {
                remoteSocket!.add(remainingBytes);
                _recordUpload(clientInfo, remainingBytes.length);
              }

              remoteSocket!.listen(
                (remoteData) {
                  _recordDownload(clientInfo, remoteData.length);
                  clientSocket.add(remoteData);
                },
                onDone: cleanup,
                onError: (_) => cleanup(),
                cancelOnError: true,
              );

              clientSub?.resume();
            } catch (_) {
              cleanup();
            }
          } else {
            Uri? uri = Uri.tryParse(target);
            if (uri == null || uri.host.isEmpty) {
              cleanup();
              return;
            }

            final host = uri.host;
            final port = uri.hasPort ? uri.port : 80;
            final pathAndQuery =
                '${uri.path.isEmpty ? '/' : uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';

            try {
              remoteSocket = await Socket.connect(
                host,
                port,
                timeout: const Duration(seconds: 10),
              );

              final rewrittenLines = <String>[
                '$method $pathAndQuery ${firstLineParts.length > 2 ? firstLineParts[2] : 'HTTP/1.1'}',
              ];
              for (int i = 1; i < lines.length; i++) {
                final line = lines[i];
                if (!line.toLowerCase().startsWith('proxy-connection:')) {
                  rewrittenLines.add(line);
                }
              }

              final rebuiltHeader =
                  utf8.encode('${rewrittenLines.join('\r\n')}\r\n\r\n');
              remoteSocket!.add(rebuiltHeader);
              _recordUpload(clientInfo, rebuiltHeader.length);

              if (remainingBytes.isNotEmpty) {
                remoteSocket!.add(remainingBytes);
                _recordUpload(clientInfo, remainingBytes.length);
              }

              remoteSocket!.listen(
                (remoteData) {
                  _recordDownload(clientInfo, remoteData.length);
                  clientSocket.add(remoteData);
                },
                onDone: cleanup,
                onError: (_) => cleanup(),
                cancelOnError: true,
              );

              clientSub?.resume();
            } catch (_) {
              cleanup();
            }
          }
        } else {
          if (remoteSocket != null) {
            _recordUpload(clientInfo, data.length);
            remoteSocket!.add(data);
          }
        }
      },
      onDone: cleanup,
      onError: (_) => cleanup(),
      cancelOnError: true,
    );
  }

  Future<void> _handleLocalWebRequest(
    Socket clientSocket,
    ClientSessionInfo clientInfo,
    String targetPath,
  ) async {
    final parsedUri = Uri.tryParse('http://localhost$targetPath');
    final pathOnly = parsedUri?.path ?? targetPath;

    if (pathOnly == '/proxy.pac') {
      final pacContent = '''
function FindProxyForURL(url, host) {
  if (isPlainHostName(host) ||
      shExpMatch(host, "*.local") ||
      isInNet(dnsResolve(host), "10.0.0.0", "255.0.0.0") ||
      isInNet(dnsResolve(host), "172.16.0.0", "255.240.0.0") ||
      isInNet(dnsResolve(host), "192.168.0.0", "255.255.0.0") ||
      isInNet(dnsResolve(host), "127.0.0.0", "255.255.255.0")) {
    return "DIRECT";
  }
  return "PROXY $_displayHost:$_httpPort; SOCKS5 $_displayHost:$_socksPort; DIRECT";
}
''';
      final body = utf8.encode(pacContent);
      final header = utf8.encode(
        'HTTP/1.1 200 OK\r\n'
        'Content-Type: application/x-ns-proxy-autoconfig\r\n'
        'Content-Length: ${body.length}\r\n'
        'Connection: close\r\n\r\n',
      );
      clientSocket.add(header);
      clientSocket.add(body);
      await clientSocket.flush();
      return;
    }

    if (pathOnly == '/tunspot-ping') {
      final jsonStr = jsonEncode({
        'app': 'TunSpot',
        'host': _displayHost,
        'httpPort': _httpPort,
        'socksPort': _socksPort,
        'pinRequired': isPinEnabled,
        'status': 'active',
      });
      final body = utf8.encode(jsonStr);
      final header = utf8.encode(
        'HTTP/1.1 200 OK\r\n'
        'Content-Type: application/json\r\n'
        'Access-Control-Allow-Origin: *\r\n'
        'Content-Length: ${body.length}\r\n'
        'Connection: close\r\n\r\n',
      );
      clientSocket.add(header);
      clientSocket.add(body);
      await clientSocket.flush();
      return;
    }

    if (pathOnly == '/tunspot-auth') {
      final submittedPin = parsedUri?.queryParameters['pin']?.trim() ?? '';
      final ok = !isPinEnabled || submittedPin == securityPin;
      if (ok) {
        clientInfo.isAuthorized = true;
        addLog('Device ${clientInfo.ip} unlocked with valid PIN.');
        onStateChanged?.call();
      } else {
        addLog('Device ${clientInfo.ip} entered wrong PIN ($submittedPin).');
      }
      final jsonStr = jsonEncode({
        'authorized': ok && !clientInfo.isPendingApproval,
        'pendingApproval': clientInfo.isPendingApproval,
        'message': ok
            ? (clientInfo.isPendingApproval
                ? 'رمز تایید شد. منتظر تایید دستی در گوشی فرستنده...'
                : 'احراز هویت با موفقیت انجام شد! دستگاه شما به VPN متصل شد.')
            : 'کد PIN وارد شده اشتباه است.',
      });
      final body = utf8.encode(jsonStr);
      final header = utf8.encode(
        'HTTP/1.1 ${ok ? '200 OK' : '401 Unauthorized'}\r\n'
        'Content-Type: application/json; charset=utf-8\r\n'
        'Access-Control-Allow-Origin: *\r\n'
        'Content-Length: ${body.length}\r\n'
        'Connection: close\r\n\r\n',
      );
      clientSocket.add(header);
      clientSocket.add(body);
      await clientSocket.flush();
      return;
    }

    // Check if web portal submitted ?pin=...
    if (parsedUri != null && parsedUri.queryParameters.containsKey('pin')) {
      final submittedPin = parsedUri.queryParameters['pin']?.trim() ?? '';
      if (!isPinEnabled || submittedPin == securityPin) {
        clientInfo.isAuthorized = true;
        addLog('Device ${clientInfo.ip} authenticated via Web Portal.');
        onStateChanged?.call();
      }
    }

    final authBadge = _isClientAllowed(clientInfo)
        ? '<span class="badge" style="color:#10b981;background:rgba(16,185,129,0.16)">● دستگاه شما مجاز و متصل است</span>'
        : '<span class="badge" style="color:#ff9f43;background:rgba(255,159,67,0.16)">🔒 نیازمند وارد کردن کد امنیتی PIN</span>';

    final pinFormHtml = (isPinEnabled && !clientInfo.isAuthorized)
        ? '''
    <form method="GET" action="/" style="margin: 14px 0;">
      <input type="password" name="pin" placeholder="کد PIN چهاررقمی را وارد کنید"
        style="padding:10px 14px;border-radius:10px;border:1px solid #00d2ff;background:#0a0f1e;color:#fff;width:65%;" />
      <button type="submit"
        style="padding:10px 16px;border-radius:10px;border:none;background:#ff7a18;color:#fff;font-weight:bold;cursor:pointer;">
        تایید PIN
      </button>
    </form>
'''
        : '';

    final html = '''
<!DOCTYPE html>
<html lang="fa" dir="rtl">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>TunSpot — درگاه اتصال هات‌اسپات VPN</title>
  <style>
    body {
      margin: 0;
      font-family: system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif;
      background: radial-gradient(circle at top right, #1e293b, #0a0f1e);
      color: #f8fafc;
      min-height: 100vh;
      display: flex;
      align-items: center;
      justify-content: center;
      padding: 20px;
    }
    .card {
      background: rgba(255, 255, 255, 0.07);
      backdrop-filter: blur(18px);
      border: 1px solid rgba(255, 255, 255, 0.15);
      border-radius: 24px;
      max-width: 460px;
      width: 100%;
      padding: 28px;
      box-shadow: 0 20px 50px rgba(0, 0, 0, 0.5);
    }
    h1 {
      margin: 0 0 8px 0;
      font-size: 26px;
      background: linear-gradient(90deg, #ff7a18, #00d2ff);
      -webkit-background-clip: text;
      -webkit-text-fill-color: transparent;
    }
    .badge {
      display: inline-block;
      padding: 4px 12px;
      border-radius: 99px;
      font-size: 13px;
      margin-bottom: 18px;
    }
    .box {
      background: rgba(10, 15, 30, 0.65);
      border: 1px solid rgba(255, 122, 24, 0.35);
      border-radius: 14px;
      padding: 14px;
      margin: 12px 0;
      direction: ltr;
      text-align: left;
      font-family: monospace;
      font-size: 15px;
      color: #ff9f43;
    }
    .step {
      font-size: 14px;
      line-height: 1.7;
      color: #cbd5e1;
      margin-top: 14px;
    }
  </style>
</head>
<body>
  <div class="card">
    $authBadge
    <h1>TunSpot v2.0</h1>
    <p>اتصال شما به هات‌اسپات برقرار است. اطلاعات اتصال دستگاه شما (${clientInfo.ip}):</p>
    $pinFormHtml
    <div class="box">
      <div><strong>Server IP:</strong> $_displayHost</div>
      <div><strong>HTTP Port:</strong> $_httpPort</div>
      <div><strong>SOCKS5 Port:</strong> $_socksPort</div>
      <div><strong>PAC URL:</strong> http://$_displayHost:$_httpPort/proxy.pac</div>
    </div>
    <div class="step">
      <strong>راهنمای سریع آیفون (iOS):</strong><br/>
      وارد Settings &gt; Wi-Fi شوید، روی علامت <strong>(i)</strong> کنار وای‌فای هات‌اسپات بزنید، در پایین صفحه <strong>Configure Proxy</strong> را روی <strong>Automatic</strong> بگذارید و آدرس <code>http://$_displayHost:$_httpPort/proxy.pac</code> را وارد کنید.
    </div>
  </div>
</body>
</html>
''';
    final body = utf8.encode(html);
    final header = utf8.encode(
      'HTTP/1.1 200 OK\r\n'
      'Content-Type: text/html; charset=utf-8\r\n'
      'Content-Length: ${body.length}\r\n'
      'Connection: close\r\n\r\n',
    );
    clientSocket.add(header);
    clientSocket.add(body);
    await clientSocket.flush();
  }

  int _findHeaderEnd(List<int> buf) {
    for (int i = 0; i <= buf.length - 4; i++) {
      if (buf[i] == 13 &&
          buf[i + 1] == 10 &&
          buf[i + 2] == 13 &&
          buf[i + 3] == 10) {
        return i + 4;
      }
    }
    return -1;
  }

  // ===========================================================================
  // SOCKS5 Proxy Server (RFC 1928)
  // ===========================================================================
  void _handleSocksClient(Socket clientSocket) {
    final clientIp = clientSocket.remoteAddress.address;
    final clientInfo = _getOrCreateClient(clientIp);

    if (!_isClientAllowed(clientInfo)) {
      clientSocket.destroy();
      return;
    }

    clientInfo.activeConnections++;
    Socket? remoteSocket;
    StreamSubscription<Uint8List>? clientSub;
    int stage = 0;
    final List<int> buffer = [];

    void cleanup() {
      clientSub?.cancel();
      remoteSocket?.destroy();
      clientSocket.destroy();
      if (clientInfo.activeConnections > 0) {
        clientInfo.activeConnections--;
      }
    }

    clientSub = clientSocket.listen(
      (Uint8List data) async {
        if (!_isClientAllowed(clientInfo)) {
          cleanup();
          return;
        }

        if (stage == 2) {
          if (remoteSocket != null) {
            _recordUpload(clientInfo, data.length);
            remoteSocket!.add(data);
          }
          return;
        }

        buffer.addAll(data);

        if (stage == 0) {
          if (buffer.length < 2) return;
          final ver = buffer[0];
          final nMethods = buffer[1];
          if (ver != 0x05) {
            cleanup();
            return;
          }
          if (buffer.length < 2 + nMethods) return;
          buffer.removeRange(0, 2 + nMethods);

          clientSocket.add(const [0x05, 0x00]);
          stage = 1;
        }

        if (stage == 1) {
          if (buffer.length < 4) return;
          final ver = buffer[0];
          final cmd = buffer[1];
          final atyp = buffer[3];

          if (ver != 0x05 || cmd != 0x01) {
            clientSocket
                .add(const [0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
            cleanup();
            return;
          }

          String targetHost = '';
          int targetPort = 0;
          int headerLen = 0;

          if (atyp == 0x01) {
            if (buffer.length < 10) return;
            targetHost =
                '${buffer[4]}.${buffer[5]}.${buffer[6]}.${buffer[7]}';
            targetPort = (buffer[8] << 8) | buffer[9];
            headerLen = 10;
          } else if (atyp == 0x03) {
            if (buffer.length < 5) return;
            final domainLen = buffer[4];
            if (buffer.length < 5 + domainLen + 2) return;
            targetHost = utf8.decode(buffer.sublist(5, 5 + domainLen),
                allowMalformed: true);
            targetPort =
                (buffer[5 + domainLen] << 8) | buffer[5 + domainLen + 1];
            headerLen = 5 + domainLen + 2;
          } else if (atyp == 0x04) {
            if (buffer.length < 22) return;
            final parts = <String>[];
            for (int i = 0; i < 16; i += 2) {
              final val = (buffer[4 + i] << 8) | buffer[5 + i];
              parts.add(val.toRadixString(16));
            }
            targetHost = parts.join(':');
            targetPort = (buffer[20] << 8) | buffer[21];
            headerLen = 22;
          } else {
            cleanup();
            return;
          }

          final extraBytes = buffer.sublist(headerLen);
          buffer.clear();
          stage = 2;
          clientSub?.pause();

          try {
            remoteSocket = await Socket.connect(
              targetHost,
              targetPort,
              timeout: const Duration(seconds: 10),
            );

            clientSocket.add(const [
              0x05,
              0x00,
              0x00,
              0x01,
              0x00,
              0x00,
              0x00,
              0x00,
              0x00,
              0x00
            ]);

            if (extraBytes.isNotEmpty) {
              _recordUpload(clientInfo, extraBytes.length);
              remoteSocket!.add(extraBytes);
            }

            remoteSocket!.listen(
              (remoteData) {
                _recordDownload(clientInfo, remoteData.length);
                clientSocket.add(remoteData);
              },
              onDone: cleanup,
              onError: (_) => cleanup(),
              cancelOnError: true,
            );

            clientSub?.resume();
          } catch (_) {
            try {
              clientSocket.add(const [
                0x05,
                0x05,
                0x00,
                0x01,
                0x00,
                0x00,
                0x00,
                0x00,
                0x00,
                0x00
              ]);
            } catch (_) {}
            cleanup();
          }
        }
      },
      onDone: cleanup,
      onError: (_) => cleanup(),
      cancelOnError: true,
    );
  }
}
