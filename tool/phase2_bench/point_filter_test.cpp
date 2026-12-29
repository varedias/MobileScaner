// Standalone regression harness for the native sensor-frame point filter.
// Build/run (no SLAM engine linkage required):
//   g++ -std=c++17 -O2 -I native/include -I third_party/eigen_headers
//       tool/phase2_bench/point_filter_test.cpp native/src/point_filter.cpp
//       -o build/point_filter_test
//   build/point_filter_test
#include "point_filter.h"

#include <cmath>
#include <cstdint>
#include <iostream>
#include <limits>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

using pointtrail::Cloud;
using pointtrail::Point;
using pointtrail::PointFilterConfig;
using pointtrail::Scan;

namespace {

void check(bool condition, const std::string& why) {
    if (!condition) throw std::runtime_error(why);
}

Point p(double x, double y, double z, float intensity = 1.0f, float curvature = 0.0f) {
    Point point;
    point.x = float(x);
    point.y = float(y);
    point.z = float(z);
    point.intensity = intensity;
    point.curvature = curvature;
    return point;
}

Scan scanOf(const std::vector<Point>& points) {
    Scan scan;
    scan.begin = 1.0;
    scan.end = 1.1;
    scan.cloud = std::make_shared<Cloud>();
    for (const auto& point : points) scan.cloud->points.push_back(point);
    return scan;
}

void testNearPointsStayUntouched() {
    auto scan = scanOf({p(39.5, 0, 0), p(40.0, 0, 0), p(10, 20, 0)});
    const auto before = scan.cloud;
    const auto stats = pointtrail::filterScanPoints(scan);
    check(stats.keptPoints == 3, "near points must be kept");
    check(stats.rejectedPoints() == 0, "no rejection near");
    check(scan.cloud == before, "no-rejection scan must not be rebuilt");
}

void testHardMaximumRange() {
    auto scan = scanOf({p(70.01, 0, 0), p(99.99, 0, 0), p(25, 0, 0)});
    const auto stats = pointtrail::filterScanPoints(scan);
    check(stats.overRangePoints == 2, "points >70m rejected as over-range");
    check(stats.keptPoints == 1, "only the 25m point is kept");
}

void testExtendedClusterNeedsThreeOtherNeighbours() {
    auto scan = scanOf({
        p(41.0, 0.0, 0), p(41.0, 0.2, 0), p(41.0, 0.4, 0), p(41.0, 0.6, 0),
        p(50.0, 0.0, 0), p(50.0, 0.2, 0), p(50.0, 0.4, 0),
    });
    const auto stats = pointtrail::filterScanPoints(scan);
    check(stats.keptPoints == 4, "4-point far cluster survives");
    check(stats.unsupportedFarPoints == 3, "3-point far cluster is isolated");
    check(stats.overRangePoints == 0, "no over-range in this case");
}

void testRejectedBeyondMaximumCannotSupportOthers() {
    auto scan = scanOf({
        p(69.9, 0.0, 0), p(69.9, 0.2, 0), p(69.9, 0.4, 0),
        p(70.2, 0.0, 0), p(70.2, 0.2, 0), p(70.2, 0.4, 0),
    });
    const auto stats = pointtrail::filterScanPoints(scan);
    check(stats.overRangePoints == 3, "three points beyond 70m");
    check(stats.unsupportedFarPoints == 3, "nearby over-range points cannot rescue 69.9m points");
    check(stats.keptPoints == 0, "everything rejected");
}

void testBoundaryAndInvalidPoints() {
    auto scan = scanOf({
        p(70.0, 0, 0),
        p(std::numeric_limits<double>::quiet_NaN(), 0, 0),
        p(std::numeric_limits<double>::infinity(), 0, 0),
        p(1, 0, 0),
    });
    const auto stats = pointtrail::filterScanPoints(scan);
    check(stats.invalidPoints == 2, "non-finite points are rejected");
    check(stats.unsupportedFarPoints == 1, "exactly 70m needs support");
    check(stats.overRangePoints == 0, "exactly 70m is not over-range");
    check(stats.keptPoints == 1, "only the 1m point remains");
}

void testDisabledRangeAndSupport() {
    PointFilterConfig disabled;
    disabled.maximumRangeMeters = 0;
    auto scan = scanOf({p(99.0, 0, 0), p(10.0, 0, 0)});
    const auto stats = pointtrail::filterScanPoints(scan, disabled);
    check(stats.keptPoints == 2, "maxRange <= 0 disables the filter");
    check(stats.rejectedPoints() == 0, "disabled filter rejects nothing");
}

void testOrderIntensityAndTimestampPreserved() {
    auto scan = scanOf({
        p(10, 0, 0, 11, 1.0f),
        p(41, 0, 0, 22, 2.0f),
        p(41, 0.2, 0, 33, 3.0f),
        p(41, 0.4, 0, 44, 4.0f),
        p(41, 0.6, 0, 55, 5.0f),
        p(50, 0, 0, 66, 6.0f),
        p(0, 30, 0, 77, 7.0f),
    });
    const auto stats = pointtrail::filterScanPoints(scan);
    check(stats.keptPoints == 6, "near, far cluster, and another near point");
    const std::vector<float> expectedIntensity{11, 22, 33, 44, 55, 77};
    const std::vector<float> expectedCurvature{1, 2, 3, 4, 5, 7};
    check(scan.cloud->points.size() == expectedIntensity.size(), "kept size");
    for (size_t i = 0; i < expectedIntensity.size(); ++i) {
        check(scan.cloud->points[i].intensity == expectedIntensity[i], "intensity/order preserved");
        check(scan.cloud->points[i].curvature == expectedCurvature[i], "timestamp/order preserved");
    }
}

void testEmptyAndNullCloud() {
    Scan empty;
    const auto a = pointtrail::filterScanPoints(empty);
    check(a.rejectedPoints() == 0 && a.keptPoints == 0, "null cloud safe");
    auto scan = scanOf({});
    const auto b = pointtrail::filterScanPoints(scan);
    check(b.rejectedPoints() == 0 && b.keptPoints == 0, "empty cloud safe");
}

} // namespace

int main() {
    try {
        testNearPointsStayUntouched();
        testHardMaximumRange();
        testExtendedClusterNeedsThreeOtherNeighbours();
        testRejectedBeyondMaximumCannotSupportOthers();
        testBoundaryAndInvalidPoints();
        testDisabledRangeAndSupport();
        testOrderIntensityAndTimestampPreserved();
        testEmptyAndNullCloud();
        std::cout << "POINT FILTER: 8/8 tests passed\n";
        return 0;
    } catch (const std::exception& e) {
        std::cerr << "POINT FILTER FAILED: " << e.what() << '\n';
        return 1;
    }
}
