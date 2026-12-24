#include "packet.h"
#include <cstring>
#include <cmath>
#include <array>
namespace fastlio {
namespace {
template<class T>T at(const uint8_t* data,size_t offset){T v;std::memcpy(&v,data+offset,sizeof(T));return v;}
}
uint32_t packetCrc32(const uint8_t* data,size_t size){
    static const auto table=[](){std::array<uint32_t,256> a{};for(uint32_t i=0;i<256;++i){uint32_t c=i;for(int bit=0;bit<8;++bit)c=(c>>1)^((c&1)?0xedb88320u:0);a[i]=c;}return a;}();
    uint32_t crc=0xffffffffu;for(size_t i=0;i<size;++i)crc=(crc>>8)^table[(crc^data[i])&255];return crc^0xffffffffu;
}
bool decodePacket(const uint8_t* d,size_t size,Packet& out,std::string& error,ImuCrcPolicy imuCrc){
    out=Packet{};error.clear();
    auto fail=[&](const char* s){error=s;return false;};
    if(!d||size<36)return fail("truncated header");
    uint16_t length=at<uint16_t>(d,1),interval=at<uint16_t>(d,3),count=at<uint16_t>(d,5);
    uint8_t type=d[10];
    if(d[0]!=0)return fail("unsupported packet version");
    if(length!=size||count==0)return fail("invalid packet length or point count");
    size_t stride=type==0?24:type==1?14:type==2?8:0;
    if(!stride)return fail("unsupported point type (requires Cartesian)");
    if(36+stride*count!=size)return fail("truncated payload");
    // Some recordings carry a nonzero IMU CRC calculated from stale sample data.
    // Compatibility is explicit and observable; it does not mean the checksum verified.
    const uint32_t suppliedCrc=at<uint32_t>(d,24);
    if(type==0&&suppliedCrc==0)return fail("missing IMU CRC");
    if(suppliedCrc!=0&&suppliedCrc!=packetCrc32(d+28,size-28)){
        if(type!=0||imuCrc==ImuCrcPolicy::Strict)return fail("CRC32 mismatch");
        out.crcWarning=true;
    }
    out.ns=at<uint64_t>(d,28);out.sequence=at<uint16_t>(d,7);out.timeType=d[11];
    // SDK2 types 0 (boot), 1 (PTP) and 2 (GPS) all carry uint64 nanoseconds.
    if(out.timeType>2)return fail("unsupported timestamp type");
    if(type==0){
        if(count!=1)return fail("invalid IMU count");
        float v[6];std::memcpy(v,d+36,24);for(float f:v)if(!std::isfinite(f))return fail("non-finite IMU");
        out.isImu=true;out.imu.angular_velocity={v[0],v[1],v[2]};out.imu.linear_acceleration={v[3]*9.81,v[4]*9.81,v[5]*9.81};return true;
    }
    out.points.reserve(count);
    for(size_t i=0;i<count;++i){
        const uint8_t* p=d+36+i*stride;Point q;
        if(type==1){q.x=at<int32_t>(p,0)*0.001f;q.y=at<int32_t>(p,4)*0.001f;q.z=at<int32_t>(p,8)*0.001f;q.intensity=p[12];}
        else{q.x=at<int16_t>(p,0)*0.01f;q.y=at<int16_t>(p,2)*0.01f;q.z=at<int16_t>(p,4)*0.01f;q.intensity=p[6];}
        uint8_t tag=p[stride-1];
        if((tag&0x30)!=0 && (tag&0x30)!=0x10)continue;
        if(q.x*q.x+q.y*q.y+q.z*q.z<0.25f)continue;
        // Protocol defines interval as last-point time minus first-point time.
        uint64_t ns=out.ns+(count>1?uint64_t(i)*interval*100/(count-1):0);
        out.points.push_back({ns,q});
    }
    return true;
}
std::vector<Scan> ScanAssembler::add(const Packet& p,uint64_t origin){
    std::vector<Scan> ready;
    for(auto& t:p.points){
        if(t.ns<origin)continue;
        int64_t next=(t.ns-origin)/100000000;
        if(next<bin)continue;
        if(next!=bin){
            if(bin>=0&&!current.cloud->empty())ready.push_back(std::move(current));
            current=Scan{};bin=next;current.begin=bin*0.1;current.end=current.begin+0.1;
        }
        if(current.cloud->size()>=60000)continue;
        Point point=t.point;point.curvature=float(double(t.ns-origin)*1e-6-current.begin*1000.);
        current.cloud->points.push_back(point);
    }
    return ready;
}
}
