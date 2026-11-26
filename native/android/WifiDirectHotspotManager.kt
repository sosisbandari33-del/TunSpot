package com.tunspot.app.tunspot

import android.annotation.SuppressLint
import android.content.Context
import android.net.wifi.p2p.WifiP2pManager
import android.os.Looper

class WifiDirectHotspotManager(private val context: Context) {
    private var manager: WifiP2pManager? = null
    private var channel: WifiP2pManager.Channel? = null

    init {
        manager = context.getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager
        channel = manager?.initialize(context, Looper.getMainLooper(), null)
    }

    @SuppressLint("MissingPermission")
    fun startGroup(onResult: (Map<String, Any>) -> Unit) {
        val mgr = manager
        val ch = channel
        if (mgr == null || ch == null) {
            onResult(
                mapOf(
                    "success" to false,
                    "message" to "Wi-Fi Direct روی این دستگاه پشتیبانی نمی‌شود."
                )
            )
            return
        }

        mgr.requestGroupInfo(ch) { existingGroup ->
            if (existingGroup != null) {
                onResult(
                    mapOf(
                        "success" to true,
                        "ssid" to (existingGroup.networkName ?: "DIRECT-TunSpot"),
                        "password" to (existingGroup.passphrase ?: "12345678"),
                        "ip" to "192.168.49.1",
                        "message" to "هات‌اسپات Wi-Fi Direct فعال است."
                    )
                )
            } else {
                mgr.createGroup(ch, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {
                        Thread.sleep(600)
                        mgr.requestGroupInfo(ch) { group ->
                            onResult(
                                mapOf(
                                    "success" to true,
                                    "ssid" to (group?.networkName ?: "DIRECT-TunSpot"),
                                    "password" to (group?.passphrase ?: "Display on Phone Settings"),
                                    "ip" to "192.168.49.1",
                                    "message" to "هات‌اسپات Wi-Fi Direct با موفقیت ساخته شد!"
                                )
                            )
                        }
                    }

                    override fun onFailure(reason: Int) {
                        onResult(
                            mapOf(
                                "success" to false,
                                "message" to "خطا در ساخت هات‌اسپات Wi-Fi Direct (کد $reason). مطمئن شوید وای‌فای و Location روشن است."
                            )
                        )
                    }
                })
            }
        }
    }

    @SuppressLint("MissingPermission")
    fun stopGroup(onResult: (Boolean) -> Unit) {
        val mgr = manager
        val ch = channel
        if (mgr == null || ch == null) {
            onResult(false)
            return
        }
        mgr.removeGroup(ch, object : WifiP2pManager.ActionListener {
            override fun onSuccess() = onResult(true)
            override fun onFailure(reason: Int) = onResult(false)
        })
    }
}
