#include "point_filter.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <unordered_map>
#include <vector>

namespace pointtrail {
namespace {

struct CellKey {
    int64_t x, y, z;
    bool operator==(const CellKey& other) const {
        return x == other.x && y == other.y && z == other.z;
    }
};

struct CellHash {
    size_t operator()(const CellKey& key) const {
        uint64_t h = 1469598103934665603ull;
        for (uint64_t value : {uint64_t(key.x), uint64_t(key.y), uint64_t(key.z)}) {
            h ^= value;
            h *= 1099511628211ull;
        }
        return size_t(h);
    }
};

inline double squaredNorm(const Point& p) {
    return double(p.x) * p.x + double(p.y) * p.y + double(p.z) * p.z;
}

inline bool finitePoint(const Point& p) {
    return std::isfinite(p.x) && std::isfinite(p.y) && std::isfinite(p.z);
}

} // namespace

PointFilterStats filterScanPoints(Scan& scan, const PointFilterConfig& config) {
    PointFilterStats stats;
    if (!scan.cloud) return stats;
    auto& points = scan.cloud->points;
    stats.inputPoints = points.size();
    if (points.empty()) return stats;

    const double maximum = std::isfinite(config.maximumRangeMeters)
        ? config.maximumRangeMeters
        : 0.0;
    const bool limitRange = maximum > 0.0;
    const double reliable = limitRange
        ? std::min(std::max(0.0, config.reliableRangeMeters), maximum)
        : 0.0;
    const bool useSupport = config.supportRadiusMeters > 0.0
        && config.minSupportNeighbors > 0
        && std::isfinite(config.supportRadiusMeters);
    const double supportRadius = useSupport ? config.supportRadiusMeters : 0.0;
    const double supportRadius2 = supportRadius * supportRadius;

    std::vector<uint8_t> keep(points.size(), 0);
    std::vector<size_t> extended;
    extended.reserve(points.size() / 8);
    std::vector<size_t> region;
    region.reserve(points.size());

    for (size_t i = 0; i < points.size(); ++i) {
        const auto& p = points[i];
        if (!finitePoint(p)) {
            ++stats.invalidPoints;
            continue;
        }
        const double r2 = squaredNorm(p);
        if (limitRange) {
            if (r2 > maximum * maximum) {
                ++stats.overRangePoints;
                continue;
            }
            if (r2 > reliable * reliable) {
                extended.push_back(i);
                region.push_back(i);
                continue;
            }
        }
        keep[i] = 1;
        region.push_back(i);
    }

    if (extended.empty() || !useSupport) {
        for (size_t i : extended) keep[i] = 1;
    } else {
        // The grid contains only points that survived the hard range/invalid
        // gates: a rejected point beyond maximumRange must not rescue another
        // unsupported far point.
        std::unordered_map<CellKey, std::vector<size_t>, CellHash> grid;
        grid.reserve(region.size() / 2 + 1);
        for (size_t i : region) {
            const auto& p = points[i];
            const CellKey key{
                int64_t(std::floor(p.x / supportRadius)),
                int64_t(std::floor(p.y / supportRadius)),
                int64_t(std::floor(p.z / supportRadius))};
            grid[key].push_back(i);
        }
        const size_t required = config.minSupportNeighbors;
        for (size_t i : extended) {
            const auto& p = points[i];
            const CellKey key{
                int64_t(std::floor(p.x / supportRadius)),
                int64_t(std::floor(p.y / supportRadius)),
                int64_t(std::floor(p.z / supportRadius))};
            size_t neighbours = 0;
            bool enough = false;
            for (int dx = -1; dx <= 1 && !enough; ++dx) {
                for (int dy = -1; dy <= 1 && !enough; ++dy) {
                    for (int dz = -1; dz <= 1 && !enough; ++dz) {
                        const auto found = grid.find(
                            CellKey{key.x + dx, key.y + dy, key.z + dz});
                        if (found == grid.end()) continue;
                        for (size_t j : found->second) {
                            if (j == i) continue;
                            const auto& q = points[j];
                            const double ddx = double(p.x) - q.x;
                            const double ddy = double(p.y) - q.y;
                            const double ddz = double(p.z) - q.z;
                            if (ddx * ddx + ddy * ddy + ddz * ddz <= supportRadius2) {
                                if (++neighbours >= required) {
                                    enough = true;
                                    break;
                                }
                            }
                        }
                    }
                }
            }
            if (enough) {
                keep[i] = 1;
            } else {
                ++stats.unsupportedFarPoints;
            }
        }
    }

    for (size_t i = 0; i < points.size(); ++i) {
        if (keep[i]) ++stats.keptPoints;
    }
    if (stats.rejectedPoints() == 0) return stats;

    Cloud filtered;
    filtered.points.reserve(stats.keptPoints);
    for (size_t i = 0; i < points.size(); ++i) {
        if (keep[i]) filtered.points.push_back(points[i]);
    }
    scan.cloud = std::make_shared<Cloud>(std::move(filtered));
    return stats;
}

} // namespace pointtrail
