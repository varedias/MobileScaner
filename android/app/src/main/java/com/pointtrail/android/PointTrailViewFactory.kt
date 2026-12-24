package com.pointtrail.android

import android.app.Activity
import android.content.Context
import android.view.View
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * 把 0.11.1 的 OpenGL ES 3.0 点云视图 [CloudView] 作为 Flutter 平台视图嵌入。
 * 手势（单指旋转、双指平移/缩放、点按）仍由 CloudView 处理；Flutter 仅覆盖自己的控件区域。
 */
internal class PointTrailViewFactory(
    private val activity: Activity,
    private val app: PointTrailApplication,
    private val bridge: PointTrailBridge,
    private val onCreated: (CloudView) -> Unit,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val session = app.session()
        val view = CloudView(activity, session.preview())
        view.setTrajectorySource(session.trajectory())
        view.onMapTap = Runnable { bridge.notifyMapTap() }
        onCreated(view)
        view.post { view.onResume() }
        return object : PlatformView {
            override fun getView(): View = view

            override fun dispose() {
                try {
                    view.onPause()
                } catch (_: Throwable) {
                    // 视图已随 Activity 销毁时忽略。
                }
                if (bridge.cloud() === view) bridge.setCloud(null)
            }
        }
    }
}
