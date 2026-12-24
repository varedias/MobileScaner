#pragma once
#include <Eigen/Dense>
#include <algorithm>
#include <chrono>
#include <deque>
#include <memory>
#include <vector>
#include <cstdint>

namespace pointtrail {
struct Point {
    float x=0, y=0, z=0, intensity=0;
    float normal_x=0, normal_y=0, normal_z=0, curvature=0; // curvature stores offset in milliseconds
};
using Points = std::vector<Point, Eigen::aligned_allocator<Point>>;
struct Cloud {
    using Ptr = std::shared_ptr<Cloud>;
    Points points;
    size_t size() const { return points.size(); }
    bool empty() const { return points.empty(); }
    void clear() { points.clear(); }
};
struct Vec3 { double x=0, y=0, z=0; };
struct ImuSample {
    using ConstPtr = std::shared_ptr<const ImuSample>;
    double time=0;
    Vec3 linear_acceleration, angular_velocity; // m/s2 and rad/s
};
struct Scan { double begin=0, end=0; Cloud::Ptr cloud=std::make_shared<Cloud>(); };
struct Vertex { float x,y,z,intensity; };
struct Pose6D { double offset_time=0, acc[3]{},gyr[3]{},vel[3]{},pos[3]{},rot[9]{}; };
inline double monotonicSeconds() {
    return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}
}
// Compatibility names for the preserved FAST-LIO vendor adapter only.
namespace fastlio {
using pointtrail::Point;using pointtrail::Points;using pointtrail::Cloud;using pointtrail::Vec3;
using pointtrail::ImuSample;using pointtrail::Scan;using pointtrail::Vertex;using pointtrail::Pose6D;
using pointtrail::monotonicSeconds;
}
// IKFoM uses this name only for profiling, without an OpenMP runtime dependency.
inline double omp_get_wtime() { return pointtrail::monotonicSeconds(); }
