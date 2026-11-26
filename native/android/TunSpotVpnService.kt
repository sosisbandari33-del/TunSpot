package com.tunspot.app.tunspot

import android.content.Intent
import android.net.ProxyInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor

class TunSpotVpnService : VpnService() {
    private var vpnInterface: ParcelFileDescriptor? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.getStringExtra("action") ?: "START"
        if (action == "STOP") {
            stopVpn()
            stopSelf()
            return START_NOT_STICKY
        }

        val host = intent?.getStringExtra("host") ?: "192.168.43.1"
        val httpPort = intent?.getIntExtra("httpPort", 10808) ?: 10808

        startVpn(host, httpPort)
        return START_STICKY
    }

    private fun startVpn(proxyHost: String, proxyPort: Int) {
        stopVpn()
        try {
            val builder = Builder()
                .setSession("TunSpot Hotspot VPN ($proxyHost:$proxyPort)")
                .setMtu(1500)
                .addAddress("10.215.173.1", 30)
                .addDnsServer("8.8.8.8")
                .addDnsServer("1.1.1.1")

            // Prevent routing loop by excluding TunSpot itself
            try {
                builder.addDisallowedApplication(packageName)
            } catch (_: Exception) {}

            // Attach Hotspot HTTP Proxy to system-wide Android VpnService (Android 10+)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                builder.setHttpProxy(ProxyInfo.buildDirectProxy(proxyHost, proxyPort))
            }

            vpnInterface = builder.establish()
        } catch (_: Exception) {
            stopVpn()
        }
    }

    private fun stopVpn() {
        try {
            vpnInterface?.close()
        } catch (_: Exception) {}
        vpnInterface = null
    }

    override fun onDestroy() {
        stopVpn()
        super.onDestroy()
    }
}
