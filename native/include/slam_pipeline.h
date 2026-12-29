#pragma once
#include "slam_engine.h"
#include "point_filter.h"
#include <atomic>
#include <condition_variable>
#include <thread>
#include <algorithm>
#include <cstring>
#include <fstream>

namespace pointtrail {
struct PreviewFrame {
    struct Chunk {
        size_t offset,count;
        uint64_t fileOffset;
        std::shared_ptr<const SlamResult> result;
    };
    uint64_t session=0,sequence=0,revision=0;
    std::string engineId;
    std::string archivePath;
    std::vector<Chunk> chunks;
    size_t pointCount=0;
    size_t copy(Vertex* destination,size_t offset,size_t capacity) const;
    bool savePcd(const std::string& path) const;
};
struct PipelineStats {
    std::string engineId,error;
    bool running=false;
    uint64_t session=0,processed=0,inputDropped=0,previewDropped=0,imuGaps=0;
    uint64_t overRangePoints=0,unsupportedFarPoints=0,invalidInputPoints=0;
    size_t queued=0;
    std::shared_ptr<const SlamResult> latest;
};
/** Bounded processing and preview lanes. No renderer/export reader takes an engine or input lock. */
class SlamPipeline {
public:
    explicit SlamPipeline(const EngineRegistry& registry=builtInEngines(),
                          PointFilterConfig pointFilter=PointFilterConfig{});
    ~SlamPipeline();
    bool selectEngine(const std::string& id);
    std::string engineId() const;
    bool start(const std::string& archivePath={},const std::string& trajectoryPath={});
    // -1: unreadable, 0: clean, 1: opened through the last committed block.
    int openArchive(const std::string& path,const std::string& engineId);
    void stop();
    bool submit(const Scan& scan);
    bool submit(ImuSample::ConstPtr imu);
    PipelineStats stats() const;
    std::shared_ptr<const PreviewFrame> preview() const;
    bool running() const{return active_.load();}
private:
    void processLoop(std::unique_ptr<SlamEngine> engine);
    void previewLoop();
    void resetOutput();
    const EngineRegistry& registry_;
    mutable std::mutex control_,input_,output_;
    std::condition_variable inputReady_,outputReady_;
    std::deque<Scan> scans_;
    ImuBatch imus_;
    std::deque<std::shared_ptr<const PreviewFrame>> results_;
    std::shared_ptr<const SlamResult> latest_;
    std::shared_ptr<const PreviewFrame> preview_;
    std::thread processing_,previewing_;
    std::ofstream archiveFile_,trajectory_;
    std::string archivePath_;
    std::atomic<bool> active_{false};
    std::string selected_,error_;
    uint64_t session_=0,processed_=0,dropped_=0,previewDropped_=0,imuGaps_=0;
    uint64_t overRangePoints_=0,unsupportedFarPoints_=0,invalidInputPoints_=0;
    PointFilterConfig pointFilter_;
    bool outputClosed_=true;
    bool drain_=false;
};
}
