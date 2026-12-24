#pragma once
#include "slam_pipeline.h"
#include "packet.h"
#include "pcap_recorder.h"
#include <map>
namespace pointtrail {
/** Session/input adapter. Algorithm work and preview accumulation live in SlamPipeline. */
class Runtime {
public:
    ~Runtime();
    bool start(const std::string& configPath,uint32_t lidarHandle,const std::string& map={},
               const std::string& trajectory={},const std::string& pcap={},uint32_t destination=0);
    int openArchive(const std::string& map,const std::string& engineId);
    bool startDemo();
    /**
     * Start the SLAM pipeline for an external live source (Capture's UDP receiver).
     * Does NOT initialise the Livox SDK sockets or the radar; raw Livox SDK2 UDP payloads
     * are pushed in via ingest(0, bytes, size, imu) from the Java loopback receiver.
     * map/trajectory are optional cache paths (map non-empty enables the 20 ms reorder window).
     */
    bool startIngest(const std::string& map,const std::string& trajectory);
    void stop();
    bool selectEngine(const std::string& id);
    void ingest(uint32_t handle,const uint8_t* data,size_t size,bool imu);
    void commandResult(const std::string& message);
    bool acknowledgeDevice(uint32_t handle,const std::string& serial);
    std::shared_ptr<const PreviewFrame> preview() const{return pipeline_.preview();}
    std::string status() const;
    std::string telemetryJson() const;
    std::string enginesJson() const;
    bool savePcd(const std::string& path) const;
private:
    void demo();
    void resetInput(uint32_t handle,bool demo);
    void accept(const fastlio::Packet& packet,bool reordered);
    void releasePending(bool flush);
    struct PendingPacket { fastlio::Packet packet; bool reordered; };
    SlamPipeline pipeline_;
    PcapRecorder recorder_;
    mutable std::mutex inputMutex_,lifecycle_;
    std::thread source_;
    std::atomic<bool> running_{false},sdk_{false},external_{false};
    std::atomic<uint32_t> expectedHandle_{0};
    uint64_t origin_=0,lastPointNs_=0,lastImuNs_=0;
    bool hasOrigin_=false,demo_=false,deviceReady_=false,reorderEnabled_=false;
    int timeType_=-1;
    int pendingClockType_=-1;
    uint16_t lastPointSequence_=0;
    std::multimap<uint64_t,PendingPacket> pending_;
    uint64_t newestNs_=0,newestPointNs_=0,newestImuNs_=0;
    fastlio::ScanAssembler assembler_;
    uint64_t packets_=0,imuPackets_=0,invalid_=0,crcWarnings_=0;
    uint64_t duplicates_=0,duplicatePoints_=0,outOfOrder_=0,reordered_=0,receivedPoints_=0,receivedImu_=0,receivedBytes_=0;
    double lastPointArrival_=0,lastImuArrival_=0;
    std::string message_="尚未开始",command_,serial_;
};
}
