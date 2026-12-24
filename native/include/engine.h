#pragma once
#include "types.h"
#include "slam_engine.h"
#include "registration_map.h"
#include <string>

namespace fastlio {
struct Config {
    Eigen::Vector3d translation{-0.011,-0.02329,0.04412}; // Mid-360: p_I = R_IL p_L + t_IL
    Eigen::Matrix3d rotation=Eigen::Matrix3d::Identity();
    float scanVoxel=0.35f, mapVoxel=0.5f, mapRadius=60.f;
    size_t maxMapPoints=120000, maxScanPoints=6000;
    size_t minimumNeighbors=5;
    float maxNeighborSquaredDistance=5.f;
    std::string name="FAST-LIO";
};
using Result=pointtrail::SlamResult;
class Engine final : public pointtrail::SlamEngine {
public:
    explicit Engine(const Config& config={},std::unique_ptr<pointtrail::RegistrationMap> map={});
    ~Engine();
    Result process(const Scan&, const std::deque<ImuSample::ConstPtr>&) override;
private:
    struct Impl;
    std::unique_ptr<Impl> impl;
};
Points voxelFilter(const Points&, float leaf);
}
