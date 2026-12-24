#include "slam_engine.h"
#include "engine.h"
#include "fasterlio_engine.h"
#include "smallpoint_engine.h"
#include "twofast_engine.h"
#include <stdexcept>

namespace pointtrail {
bool EngineRegistry::add(EngineInfo info,Factory factory){
    if(info.id.empty()||info.name.empty()||!factory)throw std::invalid_argument("Invalid SLAM engine registration");
    std::lock_guard<std::mutex> lock(mutex_);
    if(entries_.count(info.id))return false;
    std::string id=info.id;entries_.emplace(id,std::make_pair(std::move(info),std::move(factory)));order_.push_back(id);return true;
}
std::unique_ptr<SlamEngine> EngineRegistry::create(const std::string& id) const {
    Factory factory;{std::lock_guard<std::mutex> lock(mutex_);auto entry=entries_.find(id);if(entry==entries_.end())return {};factory=entry->second.second;}return factory();
}
bool EngineRegistry::contains(const std::string& id) const {std::lock_guard<std::mutex> lock(mutex_);return entries_.count(id)!=0;}
std::vector<EngineInfo> EngineRegistry::list() const {std::lock_guard<std::mutex> lock(mutex_);std::vector<EngineInfo> out;for(const auto& id:order_)out.push_back(entries_.at(id).first);return out;}
const EngineRegistry& builtInEngines(){
    static EngineRegistry registry;static std::once_flag once;
    std::call_once(once,[&]{
        registry.add({"fastlio2","FAST-LIO2","LiDAR + IMU · IEKF / ikd-Tree","有效匹配"},[]{return std::make_unique<fastlio::Engine>();});
        registry.add({"fasterlio","Faster-LIO","IEKF / 稀疏 iVox · Android 串行适配","有效匹配"},[]{return std::make_unique<fasterlio::Engine>();});
        registry.add({"smallpointlio","Small Point-LIO","Point-LIO 系列 · 30D ESKF / 点级更新","点级匹配"},[]{return std::make_unique<smallpoint::Engine>();});
        registry.add({"twofast2lamaa","2Fast-2Lamaa","连续 IMU 预积分 · GP 距离场配准","GP 重叠点"},[]{return std::make_unique<TwoFastEngine>();});
    });
    return registry;
}
}
