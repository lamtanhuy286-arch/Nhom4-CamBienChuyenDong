package com.example.nhom_4

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.NetworkInterface

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var preferPlugin = true
    private var lanPending: MethodChannel.Result? = null
    private var watch: ConnectivityManager.NetworkCallback? = null
    private val localNetwork = "android.permission.ACCESS_LOCAL_NETWORK"

    private fun lanAllowed() = Build.VERSION.SDK_INT < 37 ||
        applicationInfo.targetSdkVersion < 37 ||
        checkSelfPermission(localNetwork) == PackageManager.PERMISSION_GRANTED

    private fun networkInfo(): Map<String, Any> {
        val addresses = mutableSetOf<String>()
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces()
            while (interfaces != null && interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                if (!iface.isUp || iface.isLoopback ||
                    !(iface.name.startsWith("wlan") || iface.name.startsWith("ap") ||
                      iface.name.startsWith("eth") || iface.name.startsWith("swlan"))) continue
                iface.interfaceAddresses.forEach { it.broadcast?.hostAddress?.let(addresses::add) }
            }
        } catch (_: Exception) { /* Limited broadcast is still available. */ }
        return mapOf("allowed" to lanAllowed(), "broadcasts" to addresses.toList(),
            "emulator" to (Build.HARDWARE in listOf("goldfish", "ranchu") ||
                  Build.PRODUCT.startsWith("sdk_gphone")))
    }

    private val connections by lazy { getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "nhom4/steps")
        if (Build.VERSION.SDK_INT >= 24) {
            val monitor = object : ConnectivityManager.NetworkCallback() {
                private fun changed() {
                    runOnUiThread {
                        if (watch === this && !isDestroyed) channel.invokeMethod("networkChanged", null)
                    }
                }
                override fun onAvailable(network: Network) = changed()
                override fun onLost(network: Network) = changed()
            }
            try {
                connections.registerDefaultNetworkCallback(monitor)
                watch = monitor
            } catch (_: RuntimeException) { /* Dart periodic discovery remains enabled. */ }
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "networkInfo" -> result.success(networkInfo())
                "allowLan" -> {
                    if (lanAllowed() || pending != null || lanPending != null) {
                        result.success(lanAllowed())
                    } else {
                        lanPending = result
                        try {
                            requestPermissions(arrayOf(localNetwork), 705)
                        } catch (_: RuntimeException) {
                            lanPending = null
                            result.success(false)
                        }
                    }
                }
                "start" -> {
                    if (pending != null || lanPending != null || !StepService.available(this)) {
                        result.success("accelerometer")
                    } else {
                        preferPlugin = call.arguments != false
                        pending = result
                        StepService.event = { count -> channel.invokeMethod("steps", count) }
                        try {
                            if (Build.VERSION.SDK_INT >= 29 &&
                                checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) != PackageManager.PERMISSION_GRANTED) {
                                requestPermissions(arrayOf(Manifest.permission.ACTIVITY_RECOGNITION), 704)
                            } else launchService()
                        } catch (_: RuntimeException) { finishStart("accelerometer") }
                    }
                }
                "stop" -> {
                    stopTracking()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun finishStart(source: String) {
        StepService.started = null
        pending?.success(source)
        pending = null
    }

    private fun launchService() {
        StepService.started = { finishStart(it) }
        val intent = Intent(this, StepService::class.java).putExtra("preferPlugin", preferPlugin)
        try {
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent)
            else startService(intent)
        } catch (_: RuntimeException) { finishStart("accelerometer") }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code == 704 && pending != null) {
            if (grants.firstOrNull() == PackageManager.PERMISSION_GRANTED) launchService()
            else finishStart("accelerometer")
        } else if (code == 705) {
            lanPending?.success(lanAllowed())
            lanPending = null
        }
    }

    private fun stopTracking() {
        StepService.event = null
        finishStart("accelerometer")
        stopService(Intent(this, StepService::class.java))
    }

    override fun onDestroy() {
        watch?.let { runCatching { connections.unregisterNetworkCallback(it) } }
        watch = null
        lanPending?.success(false)
        lanPending = null
        stopTracking()
        super.onDestroy()
    }
}
