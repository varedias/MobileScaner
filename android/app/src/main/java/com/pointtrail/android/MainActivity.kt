package com.pointtrail.android

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter host of the fused MobileScaner app.
 *
 * The Activity only wires the [MappingBridge] platform channel and keeps the
 * screen on while the operator is capturing. Data acquisition lives in Dart
 * (`lib/acquisition`), the SLAM runtime + loopback ingest in Java/native
 * (`MappingBridge` / `NativeBridge`), and the task lifecycle/UI in Dart.
 */
class MainActivity : FlutterActivity() {
    private var mappingBridge: MappingBridge? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val bridge = MappingBridge(this)
        mappingBridge = bridge
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MappingBridge.CHANNEL,
        )
        channel.setMethodCallHandler(bridge)
    }

    override fun onDestroy() {
        mappingBridge?.dispose()
        mappingBridge = null
        super.onDestroy()
    }
}
