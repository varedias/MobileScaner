#pragma once
#include "engine.h"
namespace smallpoint {
struct Config {
    fastlio::Config frontend;
    float scanVoxel=.2f,mapVoxel=.2f;
};
/** Small Point-LIO's upstream 30D IMU-output ESKF, with chronological point updates. */
class Engine final:public pointtrail::SlamEngine {
public:
    explicit Engine(const Config& config={});
    ~Engine();
    pointtrail::SlamResult process(const pointtrail::Scan&,const pointtrail::ImuBatch&) override;
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
}
