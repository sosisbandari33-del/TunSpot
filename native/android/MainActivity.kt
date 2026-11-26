package com.tunspot.app

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.tunspot.app/native"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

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
                        result.success(true)
                    }
                    "stopClientVpn" -> {
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
