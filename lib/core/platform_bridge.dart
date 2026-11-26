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

class WifiDirectGroupInfo {
  final bool active;
  final String ssid;
  final String password;
  final String ip;
  final String message;

  const WifiDirectGroupInfo({
    required this.active,
    this.ssid = '',
    this.password = '',
    this.ip = '192.168.49.1',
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
  // Android Native ForegroundService, VpnService & Wi-Fi Direct Repeater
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
    } catch (_) {}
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

  static Future<WifiDirectGroupInfo> startWifiDirectHotspot() async {
    if (!Platform.isAndroid) {
      return const WifiDirectGroupInfo(
        active: false,
        message:
            'ساخت هات‌اسپات Wi-Fi Direct مخصوص اندروید است. در ویندوز از Mobile Hotspot ویندوز استفاده کنید.',
      );
    }
    try {
      final res =
          await _channel.invokeMapMethod<String, dynamic>('startWifiDirectHotspot');
      if (res != null && res['success'] == true) {
        return WifiDirectGroupInfo(
          active: true,
          ssid: (res['ssid'] ?? 'DIRECT-TunSpot').toString(),
          password: (res['password'] ?? '').toString(),
          ip: (res['ip'] ?? '192.168.49.1').toString(),
          message: (res['message'] ?? 'هات‌اسپات Wi-Fi Direct فعال شد.').toString(),
        );
      }
      return WifiDirectGroupInfo(
        active: false,
        message: (res?['message'] ?? 'خطا در فعال‌سازی Wi-Fi Direct').toString(),
      );
    } catch (_) {
      return const WifiDirectGroupInfo(
        active: false,
        message: 'سرویس نیتیو Wi-Fi Direct در دسترس نیست.',
      );
    }
  }

  static Future<void> stopWifiDirectHotspot() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('stopWifiDirectHotspot');
    } catch (_) {}
  }

  // ===========================================================================
  // Module 12: Client PIN Handshake with Sender Proxy Server
  // ===========================================================================
  static Future<(bool, String)> authenticatePinWithSender({
    required String host,
    required int httpPort,
    required String pin,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4);
    try {
      final uri = Uri.parse(
        'http://$host:$httpPort/tunspot-auth?pin=${Uri.encodeQueryComponent(pin.trim())}',
      );
      final req = await client.getUrl(uri);
      final resp = await req.close().timeout(const Duration(seconds: 4));
      final body = await resp.transform(utf8.decoder).join();
      final data = jsonDecode(body);
      if (data is Map) {
        final msg = (data['message'] ?? '').toString();
        return (resp.statusCode == 200, msg);
      }
      return (resp.statusCode == 200, 'پاسخ از سرور دریافت شد.');
    } catch (_) {
      return (false, 'عدم دسترسی به سرور هات‌اسپات برای بررسی PIN.');
    } finally {
      client.close(force: true);
    }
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
      if (resp.statusCode == 407 || resp.statusCode == 403) {
        return ProxyTestResult(
          success: false,
          latencyMs: sw.elapsedMilliseconds,
          message:
              'این هات‌اسپات با کد PIN یا تایید دستی محافظت می‌شود. لطفاً کد PIN را وارد کنید.',
        );
      }
      return ProxyTestResult(
        success: false,
        latencyMs: sw.elapsedMilliseconds,
        message: 'پاسخ نامعتبر از سرور تست دریافت شد (کد ${resp.statusCode}).',
      );
    } catch (_) {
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
