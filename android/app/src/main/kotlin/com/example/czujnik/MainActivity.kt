package com.example.czujnik

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var connectivityCallback: ConnectivityManager.NetworkCallback? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "czujnik/preferences"
        ).setMethodCallHandler { call, result ->
            val preferences =
                getSharedPreferences("czujnik_preferences", Context.MODE_PRIVATE)
            when (call.method) {
                "ensureWifi" -> {
                    val connectivityManager =
                        getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                    connectivityCallback?.let(connectivityManager::unregisterNetworkCallback)
                    val callback = object : ConnectivityManager.NetworkCallback() {
                        override fun onAvailable(network: Network) {
                            connectivityManager.bindProcessToNetwork(network)
                            runOnUiThread { result.success(true) }
                        }

                        override fun onUnavailable() {
                            runOnUiThread { result.success(false) }
                        }
                    }
                    connectivityCallback = callback
                    val request = NetworkRequest.Builder()
                        .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                        .build()
                    connectivityManager.requestNetwork(request, callback)
                }
                "loadAliases" -> {
                    result.success(preferences.getString("node_aliases", "{}"))
                }
                "saveAliases" -> {
                    val value = call.arguments as? String
                    val success =
                        value != null && preferences.edit()
                            .putString("node_aliases", value)
                            .commit()
                    result.success(success)
                }
                "loadSettings" -> {
                    result.success(preferences.getString("sensor_settings", "{}"))
                }
                "saveSettings" -> {
                    val value = call.arguments as? String
                    val success =
                        value != null && preferences.edit()
                            .putString("sensor_settings", value)
                            .commit()
                    result.success(success)
                }
                "loadHistory" -> {
                    result.success(preferences.getString("sensor_history", "{}"))
                }
                "saveHistory" -> {
                    val value = call.arguments as? String
                    val success =
                        value != null && preferences.edit()
                            .putString("sensor_history", value)
                            .commit()
                    result.success(success)
                }
                "exportCsv" -> {
                    try {
                        val csv = call.arguments as? String ?: ""
                        val file = File(cacheDir, "sensor-report-${System.currentTimeMillis()}.csv")
                        file.writeText(csv, Charsets.UTF_8)
                        val uri = androidx.core.content.FileProvider.getUriForFile(
                            this@MainActivity,
                            "${packageName}.fileprovider",
                            file
                        )
                        val intent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                            type = "text/csv"
                            putExtra(android.content.Intent.EXTRA_STREAM, uri)
                            addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(android.content.Intent.createChooser(intent, "Eksportuj raport CSV"))
                        result.success(file.absolutePath)
                    } catch (error: Exception) {
                        result.error("EXPORT_CSV", error.message, null)
                    }
                }
                "exportPdf" -> {
                    try {
                        val base64 = call.arguments as? String ?: ""
                        val bytes = android.util.Base64.decode(base64, android.util.Base64.DEFAULT)
                        val file = File(cacheDir, "sensor-report-${System.currentTimeMillis()}.pdf")
                        file.writeBytes(bytes)
                        val uri = androidx.core.content.FileProvider.getUriForFile(
                            this@MainActivity,
                            "${packageName}.fileprovider",
                            file
                        )
                        val intent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                            type = "application/pdf"
                            putExtra(android.content.Intent.EXTRA_STREAM, uri)
                            addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(android.content.Intent.createChooser(intent, "Eksportuj raport PDF"))
                        result.success(file.absolutePath)
                    } catch (error: Exception) {
                        result.error("EXPORT_PDF", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
