package com.tunspot.app.tunspot

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.tunspot.app/native"
    private val VPN_REQUEST_CODE = 9091

    private var pendingVpnHost: String = "192.168.43.1"
    private var pendingVpnHttpPort: Int = 10808
    private var pendingVpnResult: MethodChannel.Result? = null
    private var wifiDirectManager: WifiDirectHotspotManager? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        wifiDirectManager = WifiDirectHotspotManager(this)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startForegroundService" -> {
                        val host = call.argument<String>("host") ?: "192.168.43.1"
                        val port = call.argument<Int>("port") ?: 10808
                        val intent = Intent(this, TunSpotForegroundService::class.java).apply {
                            putExtra("host", host)
                            putExtra("port", port)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    }
                    "stopForegroundService" -> {
                        val intent = Intent(this, TunSpotForegroundService::class.java)
                        stopService(intent)
                        result.success(true)
                    }
                    "startClientVpn" -> {
                        pendingVpnHost = call.argument<String>("host") ?: "192.168.43.1"
                        pendingVpnHttpPort = call.argument<Int>("httpPort") ?: 10808

                        val prepareIntent = VpnService.prepare(this)
                        if (prepareIntent != null) {
                            pendingVpnResult = result
                            startActivityForResult(prepareIntent, VPN_REQUEST_CODE)
                        } else {
                            launchTunSpotVpnService(pendingVpnHost, pendingVpnHttpPort)
                            result.success(true)
                        }
                    }
                    "stopClientVpn" -> {
                        val intent = Intent(this, TunSpotVpnService::class.java).apply {
                            putExtra("action", "STOP")
                        }
                        startService(intent)
                        result.success(true)
                    }
                    "startWifiDirectHotspot" -> {
                        wifiDirectManager?.startGroup { info ->
                            runOnUiThread {
                                result.success(info)
                            }
                        } ?: result.success(mapOf("success" to false))
                    }
                    "stopWifiDirectHotspot" -> {
                        wifiDirectManager?.stopGroup { ok ->
                            runOnUiThread {
                                result.success(ok)
                            }
                        } ?: result.success(false)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun launchTunSpotVpnService(host: String, httpPort: Int) {
        val intent = Intent(this, TunSpotVpnService::class.java).apply {
            putExtra("action", "START")
            putExtra("host", host)
            putExtra("httpPort", httpPort)
        }
        startService(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_REQUEST_CODE) {
            if (resultCode == Activity.RESULT_OK) {
                launchTunSpotVpnService(pendingVpnHost, pendingVpnHttpPort)
                pendingVpnResult?.success(true)
            } else {
                pendingVpnResult?.success(false)
            }
            pendingVpnResult = null
        }
    }
}
