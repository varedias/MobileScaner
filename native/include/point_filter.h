#pragma once

#include "types.h"
#include <cstddef>

namespace pointtrail {

/// Sensor-frame point-return filter applied to every completed scan before it
/// reaches any SLAM engine.
///
/// Mid-360 recordings can contain valid-looking coordinates from far, low-
/// confidence returns (up to ~100 m in the long reference capture). Mapping
/// those returns produces sparse "floating" points far above/outside the real
/// scene. This filter is deliberately run before undistortion, registration
/// and map insertion, so those returns cannot pollute either the registration
/// map or the final PCD. Raw recordings remain untouched.
struct PointFilterConfig {
    /// Points at or below this range are kept unchanged.
    double reliableRangeMeters = 40.0;

    /// Points beyond this range are always rejected.
    double maximumRangeMeters = 70.0;

    /// Neighbourhood used to decide whether an extended-range return belongs
    /// to a real surface. Distances are Euclidean in the sensor frame.
    double supportRadiusMeters = 1.0;

    /// Minimum number of OTHER points within [supportRadiusMeters] required
    /// for a point in (reliableRangeMeters, maximumRangeMeters].
    size_t minSupportNeighbors = 3;
};

struct PointFilterStats {
    size_t inputPoints = 0;
    size_t keptPoints = 0;
    size_t overRangePoints = 0;
    size_t unsupportedFarPoints = 0;
    size_t invalidPoints = 0;

    size_t rejectedPoints() const {
        return overRangePoints + unsupportedFarPoints + invalidPoints;
    }
};

/// Applies the range / isolated-return filter to scan.cloud IN PLACE.
///
/// Only finite points with range <= maximumRangeMeters are candidates. Points
/// above reliableRangeMeters additionally need minSupportNeighbors other
/// candidates within supportRadiusMeters in the same scan. Point order,
/// intensity and per-point timestamp offsets are preserved. If nothing is
/// rejected the original cloud is left untouched.
PointFilterStats filterScanPoints(Scan& scan, const PointFilterConfig& config = {});

} // namespace pointtrail
