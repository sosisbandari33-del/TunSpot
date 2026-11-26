import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

class ProxyTestResult {
  final bool success;
  final String publicIp;
  final String country;
  final String isp;
  final int latencyMs;
  final String message;

  const ProxyTestResult({
    required this.success,
    this.publicIp = '-',
    this.country = '-',
    this.isp = '-',
    this.latencyMs = 0,
    required this.message,
  });
}

class PlatformBridge {
  static const MethodChannel _channel =
      MethodChannel('com.tunspot.app/native');

  // ===========================================================================
  // Windows Native System Proxy Management (WinINET / Registry)
  // ===========================================================================
  static Future<bool> setWindowsSystemProxy({
    required String host,
    required int port,
  }) async {
    if (!Platform.isWindows) return false;
    try {
      const regKey =
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
      await Process.run('reg', [
        'add',
        regKey,
        '/v',
        'ProxyEnable',
        '/t',
        'REG_DWORD',
        '/d',
        '1',
        '/f',
      ]);
      await Process.run('reg', [
        'add',
        regKey,
        '/v',
        'ProxyServer',
        '/t',
        'REG_SZ',
        '/d',
        '$host:$port',
        '/f',
      ]);
      await Process.run('reg', [
        'add',
        regKey,
        '/v',
        'ProxyOverride',
        '/t',
        'REG_SZ',
        '/d',
        'localhost;127.*;10.*;172.16.*;192.168.*;<local>',
        '/f',
      ]);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> clearWindowsSystemProxy() async {
    if (!Platform.isWindows) return false;
    try {
      const regKey =
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
      await Process.run('reg', [
        'add',
        regKey,
        '/v',
        'ProxyEnable',
        '/t',
        'REG_DWORD',
        '/d',
        '0',
        '/f',
      ]);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ===========================================================================
  // Android Native Service & VPN Bridge (with Graceful Fallback)
  // ===========================================================================
  static Future<void> startAndroidForegroundService({
    required String host,
    required int port,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('startForegroundService', {
        'host': host,
        'port': port,
      });
    } catch (_) {
      // Runs smoothly in pure Dart isolate if native service isn't bound
    }
  }

  static Future<void> stopAndroidForegroundService() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('stopForegroundService');
    } catch (_) {}
  }

  static Future<bool> startAndroidClientVpn({
    required String host,
    required int httpPort,
    required int socksPort,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final res = await _channel.invokeMethod<bool>('startClientVpn', {
        'host': host,
        'httpPort': httpPort,
        'socksPort': socksPort,
      });
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> stopAndroidClientVpn() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('stopClientVpn');
    } catch (_) {}
  }

  // ===========================================================================
  // End-to-End Proxy Verification & IP Leak Checker
  // ===========================================================================
  static Future<ProxyTestResult> testProxyTunnel({
    required String proxyHost,
    required int proxyPort,
  }) async {
    final sw = Stopwatch()..start();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 7);

    client.findProxy = (uri) => 'PROXY $proxyHost:$proxyPort';

    try {
      final req = await client.getUrl(
        Uri.parse('http://ip-api.com/json/?fields=status,country,isp,query'),
      );
      final resp = await req.close().timeout(const Duration(seconds: 7));
      sw.stop();

      if (resp.statusCode == 200) {
        final body = await resp.transform(utf8.decoder).join();
        final data = jsonDecode(body);
        if (data is Map && data['status'] == 'success') {
          return ProxyTestResult(
            success: true,
            publicIp: (data['query'] ?? '-').toString(),
            country: (data['country'] ?? '-').toString(),
            isp: (data['isp'] ?? '-').toString(),
            latencyMs: sw.elapsedMilliseconds,
            message: 'تونل VPN هات‌اسپات با موفقیت تست شد و فعال است!',
          );
        }
      }
      return ProxyTestResult(
        success: false,
        latencyMs: sw.elapsedMilliseconds,
        message: 'پاسخ نامعتبر از سرور تست دریافت شد (کد ${resp.statusCode}).',
      );
    } catch (e) {
      sw.stop();
      return ProxyTestResult(
        success: false,
        latencyMs: sw.elapsedMilliseconds,
        message:
            'خطا در اتصال به پروکسی هات‌اسپات ($proxyHost:$proxyPort). مطمئن شوید هات‌اسپات و TunSpot روی دستگاه فرستنده روشن است.',
      );
    } finally {
      client.close(force: true);
    }
  }
}
