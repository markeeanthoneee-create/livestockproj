package com.example.meat_livestock_app

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothSocket
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val channelName = "livestock/thermal_bluetooth"
    private val sppUuid = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            if (Build.VERSION.SDK_INT >= 31 && checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), 4701)
                result.error("BLUETOOTH_PERMISSION", "Bluetooth Nearby Devices permission is required. Grant it in Android Settings > Apps > Permissions, then retry.", null)
                return@setMethodCallHandler
            }
            @Suppress("DEPRECATION")
            val adapter = BluetoothAdapter.getDefaultAdapter()
            if (adapter == null) {
                result.error("UNSUPPORTED", "Bluetooth is unavailable on this device.", null)
                return@setMethodCallHandler
            }
            if (!adapter.isEnabled) {
                result.error("DISABLED", "Turn on Bluetooth and retry.", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "pairedPrinters" -> {
                    try {
                        val devices = adapter.bondedDevices.map { mapOf("name" to (it.name ?: "Bluetooth device"), "address" to it.address) }
                        result.success(devices)
                    } catch (e: Exception) { result.error("LIST_FAILED", e.message, null) }
                }
                "printBytes" -> {
                    val address = call.argument<String>("address")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (address == null || bytes == null) {
                        result.error("INVALID", "Printer address or receipt bytes missing.", null)
                        return@setMethodCallHandler
                    }
                    thread {
                        var socket: BluetoothSocket? = null
                        try {
                            val device: BluetoothDevice = adapter.getRemoteDevice(address)
                            socket = device.createRfcommSocketToServiceRecord(sppUuid)
                            @Suppress("DEPRECATION")
                            adapter.cancelDiscovery()
                            socket.connect()
                            socket.outputStream.write(bytes)
                            socket.outputStream.flush()
                            Thread.sleep(350)
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("PRINT_FAILED", e.message ?: "Could not print", null) }
                        } finally { try { socket?.close() } catch (_: Exception) {} }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
