#pragma once

#include "slam_engine.h"

namespace pointtrail {
/** Mobile adapter for the upstream continuous-IMU odometry and GP distance field. */
class TwoFastEngine final : public SlamEngine {
public:
    TwoFastEngine();
    ~TwoFastEngine() override;
    SlamResult process(const Scan& scan, const ImuBatch& imu) override;
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
}
