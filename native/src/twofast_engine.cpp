#include "twofast_engine.h"

#include "engine.h"
#include "imu_continuity.h"
#include "lice/lidar_odometry.h"
#include "lice/map_distance_field.h"

#include <cmath>

namespace pointtrail {
namespace {
constexpr double minimumRange = 0.5;
constexpr double maximumRange = 100.0;
constexpr double mapVoxel = 0.30;
constexpr size_t minFeatures = 24;
constexpr size_t maxRegistrationPoints = 1000;
constexpr size_t maxMapCells = 120000;
constexpr double maxImuExtrapolation = 0.010;
constexpr double timeTolerance = 1e-9;
constexpr double gravity = 9.81; // m/s^2; the map world is leveled to +UnitZ (see registerScan)

int64_t nanos(double seconds) {
    return std::llround(seconds * 1e9);
}

::Vec3 vector(const pointtrail::Vec3& sample) {
    return {sample.x, sample.y, sample.z};
}

Mat4 transform(const ::Vec3& position, const ::Vec3& rotation) {
    Mat4 pose = Mat4::Identity();
    Mat3 matrix;
    ceres::AngleAxisToRotationMatrix(rotation.data(), matrix.data());
    pose.block<3,3>(0,0) = matrix;
    pose.block<3,1>(0,3) = position;
    return pose;
}

LidarOdometryParams odometryOptions() {
    const fastlio::Config mid360;
    LidarOdometryParams options;
    options.mode = LidarOdometryMode::IMU;
    options.planar_only = true;
    options.dense_pc_output = true;
    options.unsorted_pc = true;
    options.min_range = minimumRange;
    options.max_range = maximumRange;
    options.max_feature_range = maximumRange;
    options.feature_voxel_size = mapVoxel;
    options.max_associations_per_type = 600;
    options.num_threads = 1;
    options.g = gravity;
    options.calib_px = mid360.translation.x();
    options.calib_py = mid360.translation.y();
    options.calib_pz = mid360.translation.z();
    return options;
}

MapDistFieldOptions mapOptions() {
    MapDistFieldOptions options;
    options.cell_size = mapVoxel;
    options.min_range = minimumRange;
    options.max_range = maximumRange;
    options.num_threads = 1;
    options.edge_field = false;
    options.max_num_alpha_cells = 20000;
    return options;
}

std::vector<Pointd> sampleForRegistration(const std::vector<Pointd>& features) {
    const size_t count = std::min(features.size(), maxRegistrationPoints);
    std::vector<Pointd> sampled;
    sampled.reserve(count);
    for (size_t i=0; i<count; ++i) sampled.push_back(features[i*features.size()/count]);
    return sampled;
}
}

struct TwoFastEngine::Impl final : LidarOdometryPublisher {
    MapDistField map{mapOptions(), nullptr};
    std::unique_ptr<LidarOdometry> odometry = std::make_unique<LidarOdometry>(odometryOptions(), this);
    ImuContinuity continuity;
    ImuSample::ConstPtr lastImu;
    Mat4 scanOdom = Mat4::Identity(), endOdom = Mat4::Identity();
    Mat4 lastMapPose = Mat4::Identity(), lastOdomPose = Mat4::Identity();
    Mat4 outputPose = Mat4::Identity();
    ::Vec3 initialAcceleration = ::Vec3::Zero();
    int64_t poseTime = -1, endTime = -1, cloudTime = -1;
    int64_t imuTime = -1;
    double previousScanEnd = -1;
    std::vector<Pointd> features, dense;
    bool newOdomFrame = true;
    // True once the first map pose was leveled to +UnitZ: the map world then has +Z up,
    // so world gravity is (0,0,-9.81). Never reset; the world frame stays leveled.
    bool worldLeveled = false;

    void publishTransform(int64_t time, const ::Vec3& position, const ::Vec3& rotation) override {
        poseTime = time;
        scanOdom = transform(position, rotation);
    }
    void publishGlobalOdom(int64_t time, const ::Vec3& position, const ::Vec3& rotation,
                           const ::Vec3&, const ::Vec3&) override {
        endTime = time;
        endOdom = transform(position, rotation);
    }
    void publishPc(int64_t time, const std::vector<Pointd>& cloud) override {
        cloudTime = time;
        features = cloud;
    }
    void publishPcDense(int64_t, const std::vector<Pointd>& cloud) override { dense = cloud; }
    void publishTwist(int64_t, const ::Vec3&, const ::Vec3&) override {}

    void pushImu(const ImuSample& sample) {
        const int64_t time = nanos(sample.time);
        if (time <= imuTime) return;
        odometry->addAccSample(vector(sample.linear_acceleration), time);
        odometry->addGyroSample(vector(sample.angular_velocity), time);
        imuTime = time;
    }

    void resetOdometry() {
        odometry = std::make_unique<LidarOdometry>(odometryOptions(), this);
        previousScanEnd = -1;
        imuTime = -1;
        newOdomFrame = true;
    }

    bool prepareScan(const Scan& scan, const ImuBatch& imu) {
        const bool restart = previousScanEnd >= 0 && std::abs(scan.begin - previousScanEnd) > 0.015;
        if (restart) resetOdometry();
        if (previousScanEnd < 0 && lastImu && lastImu->time <= scan.begin &&
                scan.begin - lastImu->time <= maxImuExtrapolation + timeTolerance) {
            pushImu(*lastImu);
        }
        for (const auto& sample : imu) {
            pushImu(*sample);
            if (map.cellCount() == 0) initialAcceleration += vector(sample->linear_acceleration);
        }
        if (!imu.empty()) lastImu = imu.back();
        if (!lastImu || scan.end - lastImu->time > maxImuExtrapolation + timeTolerance) {
            resetOdometry();
            return false;
        }

        auto cloud = std::make_shared<std::vector<Pointd>>();
        cloud->reserve(scan.cloud->size());
        for (const auto& p : scan.cloud->points) {
            const ::Vec3 position{p.x, p.y, p.z};
            const double offset = p.curvature * 0.001;
            if (!position.allFinite() || !std::isfinite(p.intensity) || !std::isfinite(offset) ||
                    offset < 0 || offset > scan.end - scan.begin + 1e-6 ||
                    position.squaredNorm() < minimumRange*minimumRange ||
                    position.squaredNorm() > maximumRange*maximumRange) continue;
            cloud->emplace_back(position, nanos(scan.begin + offset), p.intensity, kNoChannel, 1);
        }
        if (cloud->size() < minFeatures) {
            resetOdometry();
            return false;
        }
        const int64_t begin = nanos(scan.begin), end = nanos(scan.end);
        if (!odometry->addPc(cloud, begin)) {
            resetOdometry();
            return false;
        }
        previousScanEnd = scan.end;
        features.clear();
        dense.clear();
        return odometry->processNext(begin, end) && poseTime == begin && cloudTime == begin &&
            endTime == end && features.size() >= minFeatures && !dense.empty() &&
            scanOdom.allFinite() && endOdom.allFinite();
    }

    int countOverlap(const std::vector<Pointd>& sampled, const Mat4& pose) {
        const Mat3 rotation = pose.block<3,3>(0,0);
        const ::Vec3 translation = pose.block<3,1>(0,3);
        int count = 0;
        for (const auto& point : sampled) {
            const ::Vec3 world = rotation * point.vec3() + translation;
            const auto cell = map.getClosestCell(world);
            if (cell && (world - cell->getPt()).squaredNorm() < 0.45*0.45) ++count;
        }
        return count;
    }

    void registerScan(SlamResult& result) {
        Mat4 pose;
        if (map.cellCount() == 0) {
            pose = scanOdom;
            if (initialAcceleration.norm() > 1e-6) {
                const auto level = Eigen::Quaterniond::FromTwoVectors(initialAcceleration, ::Vec3::UnitZ());
                pose.block<3,4>(0,0) = (level.toRotationMatrix()*pose.block<3,4>(0,0)).eval();
                worldLeveled = true;
            }
            result.status = "2Fast-2Lamaa · GP 地图初始化";
        } else {
            const Mat4 prior = newOdomFrame ? lastMapPose : Mat4(lastMapPose * lastOdomPose.inverse() * scanOdom);
            const auto sampled = sampleForRegistration(features);
            pose = map.registerPts(sampled, prior, cloudTime, false, 0.5, 16);
            if (pose.allFinite()) result.effective = countOverlap(sampled, pose);
            if (!map.lastRegistrationUsable() || result.effective < int(minFeatures) ||
                    result.effective < int(sampled.size()/5) ||
                    (pose.block<3,1>(0,3)-prior.block<3,1>(0,3)).norm() > 1.0) {
                result.status = "2Fast-2Lamaa · GP 配准约束不足";
                return;
            }
            result.status = "2Fast-2Lamaa 跟踪中";
            result.tracked = true;
        }

        if (map.cellCount() + features.size() > maxMapCells) {
            map.clear();
            result.status = "2Fast-2Lamaa 跟踪中 · 切换活动地图";
        }
        map.addPts(features, pose);
        lastMapPose = pose;
        lastOdomPose = scanOdom;
        newOdomFrame = false;
        outputPose = pose * scanOdom.inverse() * endOdom;
        const Mat3 rotation = pose.block<3,3>(0,0);
        const ::Vec3 translation = pose.block<3,1>(0,3);
        result.world.reserve(dense.size());
        for (const auto& point : dense) {
            const ::Vec3 world = rotation*point.vec3() + translation;
            result.world.push_back({float(world.x()), float(world.y()), float(world.z()), point.i});
        }
    }
};

TwoFastEngine::TwoFastEngine() : impl_(std::make_unique<Impl>()) {}
TwoFastEngine::~TwoFastEngine() = default;

SlamResult TwoFastEngine::process(const Scan& scan, const ImuBatch& imu) {
    const double start = monotonicSeconds();
    if (!scan.cloud || !std::isfinite(scan.begin) || !std::isfinite(scan.end) ||
            scan.begin < 0 || scan.end <= scan.begin || scan.end - scan.begin > 0.2) {
        throw std::runtime_error("Invalid 2Fast-2Lamaa scan interval");
    }
    SlamResult result;
    result.scanEnd = scan.end;
    result.imuGaps = impl_->continuity.check(imu);
    if (impl_->prepareScan(scan, imu)) impl_->registerScan(result);
    else result.status = "2Fast-2Lamaa · 等待连续扫描与 IMU";
    result.mapPoints = impl_->map.cellCount();
    result.position = impl_->outputPose.block<3,1>(0,3);
    result.orientation = Eigen::Quaterniond(impl_->outputPose.block<3,3>(0,0)).normalized();
    // registerScan levels the map world so that the initial acceleration maps to +UnitZ;
    // gravity is therefore straight down (-Z) in that world. Before the first leveled map
    // pose exists there is no valid world, so gravity stays invalid.
    if (impl_->worldLeveled) {
        result.gravityWorld = Eigen::Vector3d(0.0, 0.0, -gravity);
        result.gravityValid = true;
    }
    result.milliseconds = (monotonicSeconds()-start)*1000.0;
    return result;
}
}
