// Sparse iVox from gaoxiang12/faster-lio, GPL-2.0; Android adapter by PointTrail.
#include "fasterlio_engine.h"
#include "ivox3d.h"

namespace fasterlio {
class VoxelMap final:public pointtrail::RegistrationMap {
    using Grid=faster_lio::IVox<3,faster_lio::IVoxNodeType::DEFAULT,pointtrail::Point>;
    Grid::Options options_;
    std::unique_ptr<Grid> grid_;
public:
    explicit VoxelMap(size_t maxPoints){options_.resolution_=.5f;options_.nearby_type_=Grid::NearbyType::NEARBY18;options_.capacity_=std::max(size_t(2),maxPoints/16+1);build({});}
    void build(const pointtrail::Points& points) override{grid_=std::make_unique<Grid>(options_);grid_->AddPoints(points);}
    void add(const pointtrail::Points& points) override{grid_->AddPoints(points);}
    void nearest(const pointtrail::Point& p,pointtrail::Points& points,std::vector<float>& distances) override{
        points.clear();distances.clear();grid_->GetClosestPoint(p,points,5,5.0);
        std::sort(points.begin(),points.end(),[&](const auto& a,const auto& b){return faster_lio::distance2(a,p)<faster_lio::distance2(b,p);});
        for(const auto& q:points)distances.push_back(faster_lio::distance2(q,p));
    }
    pointtrail::Points within(const Eigen::Vector3d& center,double radius) override{auto points=grid_->Points();points.erase(std::remove_if(points.begin(),points.end(),[&](const auto& p){return (Eigen::Vector3d(p.x,p.y,p.z)-center).cwiseAbs().maxCoeff()>radius;}),points.end());return points;}
    size_t size() const override{return grid_->NumPoints();}
    size_t allocatedSize() const override{return size();}
    bool lru() const override{return true;}
};
Engine::Engine(const fastlio::Config& original){auto config=original;config.minimumNeighbors=3;config.maxNeighborSquaredDistance=25;config.name="Faster-LIO";frontend_=std::make_unique<fastlio::Engine>(config,std::make_unique<VoxelMap>(config.maxMapPoints));}
pointtrail::SlamResult Engine::process(const pointtrail::Scan& scan,const pointtrail::ImuBatch& imus){return frontend_->process(scan,imus);}
}
