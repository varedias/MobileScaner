package com.pointtrail.android

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter host: Dart owns all UI and interaction. This Activity only wires the
 * platform channel and the OpenGL point-cloud platform view, and forwards the
 * Android lifecycle to the original capture/preview implementation.
 */
class MainActivity : FlutterActivity() {
    private var bridge: PointTrailBridge? = null
    private var cloudView: CloudView? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Keep the screen on while mapping; the keyboard uses adjustResize so Flutter panels avoid it.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val app = application as PointTrailApplication
        val bridge = PointTrailBridge(this, app)
        this.bridge = bridge
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PointTrailBridge.CHANNEL)
        bridge.attachChannel(channel)
        channel.setMethodCallHandler(bridge)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "pointtrail/cloud",
            PointTrailViewFactory(this, app, bridge) { view ->
                cloudView = view
                bridge.setCloud(view)
            },
        )
    }

    override fun onResume() {
        super.onResume()
        cloudView?.onResume()
    }

    override fun onPause() {
        cloudView?.onPause()
        super.onPause()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        bridge?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        bridge?.dispose()
        bridge = null
        cloudView = null
        super.onDestroy()
    }
}
