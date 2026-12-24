package com.pointtrail.android;

import android.app.Application;

/**
 * Minimal process owner of the fused MobileScaner app.
 *
 * <p>All live-mapping state (Capture UDP acquisition → loopback ingest → SLAM →
 * shared PCD viewer) is owned by the Flutter {@code MappingTaskController} and
 * {@link MappingBridge}; the legacy PointTrail project/quality/upload/preview
 * repositories are intentionally not started anymore.</p>
 */
public final class PointTrailApplication extends Application {
}
