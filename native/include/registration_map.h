#pragma once
#include "types.h"

namespace pointtrail {
/** Shared front-end port; concrete maps implement different registration algorithms. */
class RegistrationMap {
public:
    virtual ~RegistrationMap()=default;
    virtual void build(const Points&)=0;
    virtual void add(const Points&)=0;
    virtual void nearest(const Point&,Points&,std::vector<float>&)=0;
    virtual Points within(const Eigen::Vector3d&,double)=0;
    virtual size_t size() const=0;
    virtual size_t allocatedSize() const=0;
    virtual bool lru() const{return false;}
};
std::unique_ptr<RegistrationMap> makeKdMap(float voxel);
}
