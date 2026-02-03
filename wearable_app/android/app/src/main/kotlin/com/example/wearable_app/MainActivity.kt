package com.example.wearable_app

import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothManager
import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    private val CHANNEL = "ble_cache_channel"

    // Define un callback vacío, puedes extenderlo según necesidad
    private val gattCallback = object : BluetoothGattCallback() {}

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler {
            call, result ->
            if (call.method == "refreshDeviceCache") {
                val deviceId = call.argument<String>("deviceId")
                if (deviceId != null) {
                    val success = refreshDeviceCache(deviceId)
                    if (success) {
                        result.success("Cache refreshed")
                    } else {
                        result.error("UNAVAILABLE", "No se pudo limpiar cache", null)
                    }
                } else {
                    result.error("INVALID_ARGUMENT", "deviceId es nulo", null)
                }
            } else {
                result.notImplemented()
            }
        }
    }

    private fun refreshDeviceCache(deviceId: String): Boolean {
        val bluetoothManager = getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
        val device = bluetoothManager.adapter.bondedDevices.firstOrNull { it.address == deviceId }
                ?: return false

        val gattCallback = object : BluetoothGattCallback() {}
        val gatt = device.connectGatt(this, false, gattCallback)

        return try {
            val refreshMethod = gatt.javaClass.getMethod("refresh")
            val success = refreshMethod.invoke(gatt) as Boolean
            gatt.close()
            success
        } catch (e: Exception) {
            e.printStackTrace()
            gatt.close()
            false
        }
    }
}
