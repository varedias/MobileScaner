#pragma once
#include "types.h"
#include <string>
namespace fastlio {
struct TimedPoint { uint64_t ns; Point point; };
struct Packet {
    uint64_t ns=0;
    uint16_t sequence=0;
    uint8_t timeType=0;
    bool isImu=false;
    bool crcWarning=false;
    ImuSample imu;
    std::vector<TimedPoint> points;
};
uint32_t packetCrc32(const uint8_t* data,size_t size);
// SDK2 v0 Ethernet data header, little-endian; bounds checked before any payload read.
enum class ImuCrcPolicy { Compatible, Strict };
bool decodePacket(const uint8_t* data,size_t size,Packet& result,std::string& error,ImuCrcPolicy imuCrc=ImuCrcPolicy::Compatible);
class ScanAssembler {
public:
    std::vector<Scan> add(const Packet&,uint64_t origin);
private:
    Scan current;
    int64_t bin=-1;
};
}
