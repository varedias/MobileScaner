#pragma once
#include "types.h"
#include <Eigen/Geometry>
#include <stdexcept>

namespace fastlio {
/** Startup statistics and gyro-transported gravity for an already moving recording.
 * Motion is never labelled as a measured gyro bias. LiDAR updates must refine this
 * warm start; a stationary beginning remains the preferred calibration procedure.
 */
class ImuInitialization {
public:
    void add(const pointtrail::ImuSample& sample){
        Eigen::Vector3d gyro(sample.angular_velocity.x,sample.angular_velocity.y,sample.angular_velocity.z);
        Eigen::Vector3d acc(sample.linear_acceleration.x,sample.linear_acceleration.y,sample.linear_acceleration.z);
        if(count_){double dt=sample.time-lastTime_;if(dt>0&&dt<=.05)rotation_=(rotation_*increment((lastGyro_+gyro)*(.5*dt))).normalized();}
        ++count_;Eigen::Vector3d dg=gyro-meanGyro_,da=acc-meanAcc_;
        meanGyro_+=dg/double(count_);meanAcc_+=da/double(count_);
        gyroM2_+=dg.cwiseProduct(gyro-meanGyro_);accM2_+=da.cwiseProduct(acc-meanAcc_);
        transportedAcc_+=rotation_*acc;normSum_+=acc.norm();lastGyro_=gyro;lastTime_=sample.time;
    }
    bool moving() const{
        if(count_<2)return false;
        return meanGyro_.norm()>.05||(gyroM2_/double(count_-1)).maxCoeff()>.0004||(accM2_/double(count_-1)).maxCoeff()>.09;
    }
    Eigen::Vector3d gyroBias() const{return moving()?Eigen::Vector3d::Zero().eval():meanGyro_;}
    Eigen::Vector3d stationaryAcceleration() const{return meanAcc_;}
    Eigen::Vector3d localAcceleration(double end) const{
        if(!count_)return {0,0,9.81};
        Eigen::Quaterniond atEnd=rotation_;double dt=end-lastTime_;if(dt>0&&dt<=.02)atEnd=(atEnd*increment(lastGyro_*dt)).normalized();
        Eigen::Vector3d local=atEnd.conjugate()*(transportedAcc_/double(count_));
        if(!local.allFinite()||local.norm()<.1)throw std::runtime_error("IMU startup gravity is unobservable; restart with the sensor stationary");
        return local.normalized()*(normSum_/double(count_));
    }
private:
    static Eigen::Quaterniond increment(const Eigen::Vector3d& angle){double norm=angle.norm();return norm<1e-12?Eigen::Quaterniond::Identity():Eigen::Quaterniond(Eigen::AngleAxisd(norm,angle/norm));}
    size_t count_=0;
    double lastTime_=0,normSum_=0;
    Eigen::Quaterniond rotation_=Eigen::Quaterniond::Identity();
    Eigen::Vector3d meanGyro_=Eigen::Vector3d::Zero(),meanAcc_=Eigen::Vector3d::Zero(),gyroM2_=Eigen::Vector3d::Zero(),accM2_=Eigen::Vector3d::Zero(),transportedAcc_=Eigen::Vector3d::Zero(),lastGyro_=Eigen::Vector3d::Zero();
};
}
