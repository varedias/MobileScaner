#pragma once
#include "types.h"
#include <Eigen/Geometry>
#include <functional>
#include <map>
#include <mutex>
#include <string>

namespace pointtrail {
using ImuBatch=std::deque<ImuSample::ConstPtr>;
struct SlamResult {
    enum class CloudUpdate { Append, Replace };
    std::string status="等待 IMU 初始化";
    Eigen::Vector3d position=Eigen::Vector3d::Zero();
    Eigen::Quaterniond orientation=Eigen::Quaterniond::Identity();
    // Gravity acceleration in the same world frame as position/orientation and the preview
    // points, in m/s^2, pointing down (e.g. (0,0,-9.81) for a z-up world). Not viewer axes.
    Eigen::Vector3d gravityWorld=Eigen::Vector3d::Zero();
    bool gravityValid=false;
    std::vector<Vertex> world; // Newly registered points, not the full historical map.
    CloudUpdate cloudUpdate=CloudUpdate::Append;
    size_t mapPoints=0,effective=0,imuGaps=0;
    double milliseconds=0,scanEnd=-1;
    bool tracked=false;
};
class SlamEngine {
public:
    virtual ~SlamEngine()=default;
    virtual SlamResult process(const Scan&,const ImuBatch&)=0;
};
struct EngineInfo {
    std::string id,name,description,matchLabel="有效约束";
};
class EngineRegistry {
public:
    using Factory=std::function<std::unique_ptr<SlamEngine>()>;
    bool add(EngineInfo info,Factory factory);
    std::unique_ptr<SlamEngine> create(const std::string& id) const;
    std::vector<EngineInfo> list() const;
    bool contains(const std::string& id) const;
private:
    mutable std::mutex mutex_;
    std::map<std::string,std::pair<EngineInfo,Factory>> entries_;
    std::vector<std::string> order_;
};
const EngineRegistry& builtInEngines();
}
