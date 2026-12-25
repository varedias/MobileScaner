// Small Point-LIO (MIT, Yingjie Huang) filter/map; PointTrail scheduling and SI adapter.
#include "smallpoint_engine.h"
#include "imu_initialization.h"
#include "imu_continuity.h"
#include "estimator.h"
#include <stdexcept>

namespace smallpoint {
using namespace pointtrail;
struct Engine::Impl {
    Config config;
    small_point_lio::Parameters parameters{};
    small_point_lio::Estimator estimator;
    Eigen::Matrix<double,30,30> noise;
    fastlio::ImuInitialization initialization;
    ImuSample::ConstPtr lastImu;
    size_t initCount=0,frames=0;
    bool initialized=false,mapReady=false,dynamicReady=false;
    double previousEnd=-1;
    ImuContinuity continuity;
    explicit Impl(const Config& c):config(c){
        if(c.scanVoxel<=0||c.mapVoxel<=0||c.frontend.maxMapPoints<100||c.frontend.maxScanPoints<10)throw std::invalid_argument("Invalid Small Point-LIO configuration");
        parameters.point_filter_num=1;parameters.min_distance_squared=.25;parameters.max_distance_squared=10000;
        parameters.space_downsample=true;parameters.space_downsample_leaf_size=c.scanVoxel;
        parameters.gravity={0,0,-9.81};parameters.check_satu=true;parameters.fix_gravity_direction=true;
        parameters.satu_acc=3*9.81*.99;parameters.satu_gyro=35*.99;parameters.acc_norm=9.81;
        parameters.map_resolution=c.mapVoxel;parameters.init_map_size=10;parameters.map_capacity=c.frontend.maxMapPoints+1;
        parameters.extrinsic_est_en=false;parameters.extrinsic_T=c.frontend.translation;parameters.extrinsic_R=c.frontend.rotation;
        parameters.laser_point_cov=.01;parameters.imu_meas_acc_cov=.01;parameters.imu_meas_omg_cov=.01;
        parameters.velocity_cov=20;parameters.omg_cov=1000;parameters.acceleration_cov=500;parameters.bg_cov=.0001;parameters.ba_cov=.0001;
        parameters.plane_threshold=.1;parameters.match_sqaured=81;
        estimator.parameters=&parameters;estimator.Lidar_T_wrt_IMU=parameters.extrinsic_T;estimator.Lidar_R_wrt_IMU=parameters.extrinsic_R;
        estimator.imu_acceleration_scale=1;estimator.reset();noise=estimator.process_noise_cov();
    }
    size_t validate(const Scan& scan,const ImuBatch& imus){
        if(!scan.cloud||scan.cloud->empty()||imus.empty())throw std::runtime_error("Point-LIO requires point cloud and IMU");
        if(!std::isfinite(scan.begin)||!std::isfinite(scan.end)||scan.begin<0||scan.end<scan.begin||scan.end-scan.begin>.2||(previousEnd>=0&&(scan.begin<previousEnd-.001||scan.begin-previousEnd>.15)))throw std::runtime_error("Point-LIO scan timestamp discontinuity");
        return continuity.check(imus);
    }
    Eigen::Vector3f world(const Point& p) const{
        return (estimator.kf.x.rotation*(parameters.extrinsic_R*Eigen::Vector3d(p.x,p.y,p.z)+parameters.extrinsic_T)+estimator.kf.x.position).cast<float>();
    }
    void imuUpdate(const ImuSample& sample){
        estimator.kf.predict_state(sample.time);estimator.kf.predict_cov(sample.time,noise);
        estimator.angular_velocity={sample.angular_velocity.x,sample.angular_velocity.y,sample.angular_velocity.z};
        estimator.linear_acceleration={sample.linear_acceleration.x,sample.linear_acceleration.y,sample.linear_acceleration.z};
        estimator.kf.update_imu();
    }
    SlamResult process(const Scan& scan,const ImuBatch& imus){
        SlamResult out;out.scanEnd=scan.end;out.imuGaps=validate(scan,imus);
        if(scan.end-imus.back()->time>.02){out.status="Small Point-LIO 等待覆盖扫描末尾的 IMU";return out;}
        previousEnd=scan.end;
        if(!initialized){
            for(const auto& imu:imus){initialization.add(*imu);++initCount;lastImu=imu;}
            if(initCount>=200){
                auto& x=estimator.kf.x;Eigen::Vector3d acceleration=initialization.moving()?initialization.localAcceleration(scan.end):initialization.stationaryAcceleration();
                if(acceleration.norm()<.1)throw std::runtime_error("Point-LIO startup gravity unavailable");x.gravity=-acceleration.normalized()*9.81;
                // A stationary bias is calibrated; actual startup rotation remains angular motion.
                x.bg=initialization.gyroBias();x.omg=Eigen::Vector3d(lastImu->angular_velocity.x,lastImu->angular_velocity.y,lastImu->angular_velocity.z)-x.bg;
                x.acceleration={lastImu->linear_acceleration.x,lastImu->linear_acceleration.y,lastImu->linear_acceleration.z};
                estimator.kf.init_timestamp(scan.end);initialized=true;dynamicReady=!initialization.moving();
                if(initialization.moving()){estimator.kf.P.block<3,3>(21,21).diagonal().setConstant(.01);estimator.kf.P.block<3,3>(24,24).diagonal().setConstant(.01);}
            }
            out.status=initialization.moving()?"Small Point-LIO 动态初始化":"Small Point-LIO 初始化：请保持静止";return out;
        }
        auto points=fastlio::voxelFilter(scan.cloud->points,config.scanVoxel);
        std::sort(points.begin(),points.end(),[](const auto& a,const auto& b){return a.curvature<b.curvature;});
        if(points.size()>config.frontend.maxScanPoints){Points limited;size_t stride=(points.size()+config.frontend.maxScanPoints-1)/config.frontend.maxScanPoints;for(size_t i=0;i<points.size();i+=stride)limited.push_back(points[i]);points.swap(limited);}
        const bool bootstrap=!mapReady;size_t i=0,j=0,accepted=0;out.world.reserve(points.size());
        while(i<points.size()||j<imus.size()){
            double time=i<points.size()?scan.begin+double(points[i].curvature)*.001:std::numeric_limits<double>::infinity();
            if(j<imus.size()&&imus[j]->time<=time){imuUpdate(*imus[j++]);continue;}
            const auto& p=points[i++];estimator.kf.predict_state(time);Eigen::Vector3f registered;
            if(mapReady){estimator.point_lidar_frame={p.x,p.y,p.z};accepted+=estimator.kf.update_point();registered=estimator.point_odom_frame;}
            else registered=world(p);
            estimator.ivox->add_point(registered);out.world.push_back({registered.x(),registered.y(),registered.z(),p.intensity});
        }
        estimator.kf.predict_state(scan.end);estimator.kf.predict_cov(scan.end,noise);
        if(!estimator.kf.x.position.allFinite()||!estimator.kf.x.rotation.allFinite()||!estimator.kf.P.allFinite())throw std::runtime_error("Small Point-LIO non-finite filter state");
        if(points.size()>=10)mapReady=true;
        ++frames;out.position=estimator.kf.x.position;out.orientation=Eigen::Quaterniond(estimator.kf.x.rotation).normalized();out.effective=accepted;
        // kf.x.gravity is the world-frame gravity acceleration estimated by the ESKF
        // (velocity update: rotation*acceleration + gravity); it is seeded at initialization.
        out.gravityWorld=estimator.kf.x.gravity;out.gravityValid=out.gravityWorld.allFinite();
        if(!dynamicReady){
            if(frames>=10&&accepted>=50){
                estimator.ivox=std::make_shared<small_point_lio::SmallIVox>(parameters.map_resolution,parameters.map_capacity);
                for(const auto& p:out.world)estimator.ivox->add_point(Eigen::Vector3f(p.x,p.y,p.z));
                dynamicReady=true;out.cloudUpdate=SlamResult::CloudUpdate::Replace;
            }else{out.world.clear();out.status="Small Point-LIO 动态起步校正中";return out;}
        }
        out.mapPoints=estimator.ivox->size();out.tracked=!bootstrap&&accepted>=10;
        out.status=out.tracked?"Small Point-LIO 跟踪中":bootstrap?"Small Point-LIO 地图已初始化":"Small Point-LIO 匹配不足";
        if(!bootstrap&&!out.tracked)out.world.clear();
        if(initialization.moving())out.status+=" · 动态起步，建议静止初始化";
        return out;
    }
};
Engine::Engine(const Config& config):impl_(std::make_unique<Impl>(config)){}
Engine::~Engine()=default;
SlamResult Engine::process(const Scan& scan,const ImuBatch& imus){double start=monotonicSeconds();auto result=impl_->process(scan,imus);result.milliseconds=(monotonicSeconds()-start)*1000;return result;}
}
