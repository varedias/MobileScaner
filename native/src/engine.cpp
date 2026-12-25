// Standalone orchestration and measurement model adapted from hku-mars/FAST_LIO laserMapping.cpp.
// Distributed under GPL-2.0; see LICENSE and THIRD_PARTY_NOTICES.md.
#include "engine.h"
#include "imu_continuity.h"
#include "IMU_Processing.hpp"
#include <unordered_map>
#include <stdexcept>

namespace fastlio {
namespace {
struct Key { int x,y,z; bool operator==(const Key& b)const{return x==b.x&&y==b.y&&z==b.z;} };
struct Hash { size_t operator()(const Key& k)const{return size_t(k.x)*73856093u ^ size_t(k.y)*19349663u ^ size_t(k.z)*83492791u;} };
thread_local void* activeEngine=nullptr; // upstream IKFoM accepts a plain function pointer
Point transform(const Point& p,const state_ikfom& s) {
    Eigen::Vector3d w=s.rot*(s.offset_R_L_I*Eigen::Vector3d(p.x,p.y,p.z)+s.offset_T_L_I)+s.pos;
    Point q=p; q.x=w.x();q.y=w.y();q.z=w.z();return q;
}
}
Points voxelFilter(const Points& in,float leaf) {
    if(!(leaf>0))throw std::invalid_argument("voxel leaf must be positive");
    struct Sum { double x=0,y=0,z=0,i=0,t=0; int n=0; };
    std::unordered_map<Key,Sum,Hash> cells;cells.reserve(in.size());
    for(const auto& p:in){
        if(!std::isfinite(p.x)||!std::isfinite(p.y)||!std::isfinite(p.z))continue;
        auto& v=cells[{int(std::floor(p.x/leaf)),int(std::floor(p.y/leaf)),int(std::floor(p.z/leaf))}];
        v.x+=p.x;v.y+=p.y;v.z+=p.z;v.i+=p.intensity;v.t+=p.curvature;++v.n;
    }
    Points out;out.reserve(cells.size());
    for(const auto& cell:cells){const auto& v=cell.second;Point p;p.x=v.x/v.n;p.y=v.y/v.n;p.z=v.z/v.n;p.intensity=v.i/v.n;p.curvature=v.t/v.n;out.push_back(p);}
    return out;
}
struct Engine::Impl {
    Config config;
    esekfom::esekf<state_ikfom,12,input_ikfom> filter;
    ImuProcess imu;
    pointtrail::ImuContinuity continuity;
    std::unique_ptr<pointtrail::RegistrationMap> map;
    Points body;
    size_t effective=0, frames=0;
    double residualRms=0;
    bool dynamicReady=false;
    double previousEnd=-1;
    bool failed=false;
    explicit Impl(const Config& c,std::unique_ptr<pointtrail::RegistrationMap> provided):config(c),map(provided?std::move(provided):pointtrail::makeKdMap(c.mapVoxel)) {
        if(c.scanVoxel<=0||c.mapVoxel<=0||c.maxMapPoints<100||c.maxScanPoints<10)throw std::invalid_argument("invalid core configuration");
        imu.set_extrinsic(c.translation,c.rotation);
        double eps[23];std::fill(eps,eps+23,0.001);
        filter.init_dyn_share(get_f,df_dx,df_dw,measurement,4,eps);
    }
    static void measurement(state_ikfom& s,esekfom::dyn_share_datastruct<double>& d){static_cast<Impl*>(activeEngine)->measure(s,d);}
    void compactMap(const state_ikfom& s){
        Point center;center.x=s.pos.x();center.y=s.pos.y();center.z=s.pos.z();
        Points local=map->within(s.pos,config.mapRadius);local=voxelFilter(local,config.mapVoxel);
        auto distance=[&](const Point& p){float x=p.x-center.x,y=p.y-center.y,z=p.z-center.z;return x*x+y*y+z*z;};
        if(local.size()>config.maxMapPoints){std::nth_element(local.begin(),local.begin()+config.maxMapPoints,local.end(),[&](const Point& a,const Point& b){return distance(a)<distance(b);});local.resize(config.maxMapPoints);}
        map->build(local);
    }
    void measure(state_ikfom& s,esekfom::dyn_share_datastruct<double>& d){
        std::vector<Eigen::Matrix<double,1,12>> rows;std::vector<double> residuals;
        rows.reserve(body.size());residuals.reserve(body.size());
        for(const auto& p:body){
            const auto world=transform(p,s);Points near;std::vector<float> dist;
            map->nearest(world,near,dist);
            if(near.size()<config.minimumNeighbors||dist.back()>config.maxNeighborSquaredDistance)continue;
            Eigen::Vector4f plane;
            bool planeValid=false;
            if(near.size()==5)planeValid=esti_plane(plane,near,0.1f);
            else{ // Faster-LIO permits 3--5 neighbors in its sparse voxel search.
                Eigen::MatrixXf a(near.size(),3);for(size_t i=0;i<near.size();++i)a.row(i)<<near[i].x,near[i].y,near[i].z;
                Eigen::Vector3f n=a.colPivHouseholderQr().solve(Eigen::VectorXf::Constant(near.size(),-1));float norm=n.norm();
                if(norm>1e-6){plane<<n/norm,1.f/norm;planeValid=true;for(const auto& q:near)if(std::abs(plane[0]*q.x+plane[1]*q.y+plane[2]*q.z+plane[3])>.1f)planeValid=false;}
            }
            if(!planeValid||!plane.allFinite())continue;
            const Eigen::Vector3d pb(p.x,p.y,p.z), n=plane.head<3>().cast<double>();
            double r=n.dot(Eigen::Vector3d(world.x,world.y,world.z))+plane[3];
            if(1.-0.9*std::abs(r)/std::sqrt(std::max(pb.norm(),0.001))<=0.9)continue;
            Eigen::Vector3d pi=s.offset_R_L_I*pb+s.offset_T_L_I;
            Eigen::Vector3d C=s.rot.conjugate()*n, A=pi.cross(C);
            Eigen::Matrix<double,1,12> row;row<<n.transpose(),A.transpose(),0,0,0,0,0,0; // calibrated, fixed extrinsics
            rows.push_back(row);residuals.push_back(-r);
        }
        effective=rows.size();residualRms=0;for(double r:residuals)residualRms+=r*r;if(effective)residualRms=std::sqrt(residualRms/effective);
        if(effective<10){d.valid=false;return;}
        d.h_x.resize(effective,12);d.h.resize(effective);
        for(size_t i=0;i<effective;++i){d.h_x.row(i)=rows[i];d.h[i]=residuals[i];}
    }
    Result process(const Scan& scan,const std::deque<ImuSample::ConstPtr>& samples){
        Result out;
        if(failed){out.status="时间戳或 IMU 中断，请重新开始";return out;}
        if(samples.empty()||!scan.cloud||scan.cloud->empty()){out.status="等待有效点云和 IMU";return out;}
        if(!std::isfinite(scan.begin)||!std::isfinite(scan.end)||scan.begin<0||scan.end<scan.begin||scan.end-scan.begin>0.2 || (previousEnd>=0&&(scan.begin<previousEnd-0.001||scan.begin-previousEnd>0.15))){failed=true;out.status="扫描时间不连续，请重新开始";return out;}
        try{out.imuGaps=continuity.check(samples);}catch(const std::exception& e){failed=true;out.status=std::string("IMU 数据异常，请重新开始：")+e.what();return out;}
        double last=samples.back()->time;
        if(scan.end-last>0.02){out.status="等待覆盖扫描末尾的 IMU";return out;}
        previousEnd=scan.end;
        MeasureGroup m;m.lidar_beg_time=scan.begin;m.lidar_end_time=scan.end;m.lidar=scan.cloud;m.imu=samples;
        auto corrected=std::make_shared<Cloud>();imu.Process(m,filter,corrected);
        if(corrected->empty()){out.status=imu.moving_initialization()?"动态起步初始化：运动不作为陀螺零偏，等待点云约束":"初始化中：请保持雷达静止约 2 秒";return out;}
        body=voxelFilter(corrected->points,config.scanVoxel);
        if(body.size()>config.maxScanPoints){Points reduced;size_t step=(body.size()+config.maxScanPoints-1)/config.maxScanPoints;for(size_t i=0;i<body.size();i+=step)reduced.push_back(body[i]);body.swap(reduced);}
        if(body.size()<10){out.status="有效点不足";return out;}
        bool bootstrap=map->allocatedSize()==0;
        if(!bootstrap){activeEngine=this;double solve=0;filter.update_iterated_dyn_share_modified(0.001,solve);activeEngine=nullptr;}
        auto s=filter.get_x();out.position=s.pos;out.orientation=Eigen::Quaterniond(s.rot.toRotationMatrix());out.effective=effective;
        // s.grav is the estimated gravity acceleration in the world frame (added to the
        // world-rotated specific force in get_f), i.e. pointing down, magnitude ~9.81 m/s^2.
        out.gravityWorld=Eigen::Vector3d(s.grav[0],s.grav[1],s.grav[2]);
        const bool stateFinite=s.pos.allFinite()&&out.orientation.coeffs().allFinite();
        out.gravityValid=stateFinite&&out.gravityWorld.allFinite();
        if(!stateFinite){failed=true;out.status="滤波状态异常，请重新开始";return out;}
        if(!bootstrap&&effective<10){out.status="匹配不足：当前仅 IMU 预测";return out;}
        Points world;world.reserve(body.size());
        for(const auto& p:body){auto w=transform(p,s);world.push_back(w);out.world.push_back({w.x,w.y,w.z,w.intensity});}
        if(bootstrap)map->build(world);else map->add(world);
        ++frames;
        // Apply the memory bound during unpublished warmup as well.
        if(!map->lru()&&(frames%20==0||map->allocatedSize()>config.maxMapPoints))compactMap(s);
        if(imu.moving_initialization()&&!dynamicReady){
            // Initial velocity/gravity are uncertain for a recording that starts moving.
            // Refine against LiDAR privately; do not bake those transient poses into the
            // visible history. Replace the temporary registration map when it settles.
            if(frames>=10&&effective>=50&&residualRms<.08){
                map->build(world);
                if(map->size()>config.maxMapPoints)compactMap(s);
                dynamicReady=true;out.cloudUpdate=Result::CloudUpdate::Replace;
            }else{out.world.clear();out.status="动态起步校正中：等待稳定点云约束，暂不发布地图";return out;}
        }
        out.mapPoints=map->size();out.tracked=!bootstrap;out.status=bootstrap?"地图已初始化":config.name+" 跟踪中";if(imu.moving_initialization())out.status+=" · 动态起步，建议静止初始化";return out;
    }
};
Engine::Engine(const Config& c,std::unique_ptr<pointtrail::RegistrationMap> map):impl(std::make_unique<Impl>(c,std::move(map))){}
Engine::~Engine()=default;
Result Engine::process(const Scan& scan,const std::deque<ImuSample::ConstPtr>& samples){double t=monotonicSeconds();auto r=impl->process(scan,samples);r.scanEnd=scan.end;r.milliseconds=(monotonicSeconds()-t)*1000;return r;}
}
