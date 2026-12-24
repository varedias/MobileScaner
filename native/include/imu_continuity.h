#pragma once
#include "slam_engine.h"
#include <cmath>
#include <stdexcept>

namespace pointtrail {
/** Count real inter-sample gaps across scan boundaries, independently of scan-end time. */
class ImuContinuity {
    double previous_=-1;
public:
    static constexpr double reportGap=.05,maxGap=.25,tolerance=1e-9;
    size_t check(const ImuBatch& batch){
        double last=previous_;size_t gaps=0;
        for(const auto& sample:batch){
            Eigen::Vector3d a(sample->linear_acceleration.x,sample->linear_acceleration.y,sample->linear_acceleration.z),g(sample->angular_velocity.x,sample->angular_velocity.y,sample->angular_velocity.z);
            if(!a.allFinite()||!g.allFinite()||!std::isfinite(sample->time)||sample->time<0||a.norm()<.1)throw std::runtime_error("invalid IMU sample");
            if(last>=0){double gap=sample->time-last;if(gap < -tolerance||gap>maxGap+tolerance)throw std::runtime_error("IMU timestamp rollback or outage over 250 ms");if(gap>reportGap+tolerance)++gaps;}
            last=sample->time;
        }
        previous_=last;return gaps;
    }
};
}
