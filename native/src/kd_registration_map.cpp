#include "registration_map.h"
#include "ikd_Tree.h"

namespace pointtrail {
class KdMap final:public RegistrationMap {
    float voxel_;
    std::unique_ptr<KD_TREE<Point>> tree_;
public:
    explicit KdMap(float voxel):voxel_(voxel){build({});}
    void build(const Points& points) override{auto fresh=std::make_unique<KD_TREE<Point>>();fresh->set_downsample_param(voxel_);if(!points.empty()){auto copy=points;fresh->Build(copy);}tree_=std::move(fresh);}
    void add(const Points& points) override{auto copy=points;tree_->Add_Points(copy,true);}
    void nearest(const Point& point,Points& points,std::vector<float>& distance) override{tree_->Nearest_Search(point,5,points,distance);}
    Points within(const Eigen::Vector3d& center,double radius) override{BoxPointType box;for(int i=0;i<3;++i){box.vertex_min[i]=center[i]-radius;box.vertex_max[i]=center[i]+radius;}Points points;tree_->Box_Search(box,points);return points;}
    size_t size() const override{return tree_->Root_Node?tree_->validnum():0;}
    size_t allocatedSize() const override{return tree_->size();}
};
std::unique_ptr<RegistrationMap> makeKdMap(float voxel){return std::make_unique<KdMap>(voxel);}
}
