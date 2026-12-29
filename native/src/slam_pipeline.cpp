#include "slam_pipeline.h"
#include <chrono>
#include <stdexcept>
#include <cmath>
#include <iomanip>
#include <limits>

namespace pointtrail {
namespace {
constexpr uint32_t archiveMagic=0x314d5450; // PTM1, little endian.
constexpr uint32_t committed=0x4b4f5450;
constexpr uint32_t appendBlock=0,replaceBlock=1;
constexpr size_t maxBlockPoints=16*1024*1024;
static_assert(sizeof(Vertex)==16);

void addBlock(PreviewFrame& frame,bool replace,size_t count,uint64_t offset,
              std::shared_ptr<const SlamResult> result={}){
    if(replace){
        frame.chunks.clear();
        frame.pointCount=0;
        ++frame.revision;
    }
    if(count){
        frame.chunks.push_back({frame.pointCount,count,offset,std::move(result)});
        frame.pointCount+=count;
    }
    ++frame.sequence;
}
}

size_t PreviewFrame::copy(Vertex* destination,size_t offset,size_t capacity) const {
    if(offset>=pointCount||!capacity)return 0;
    std::ifstream file;
    if(!archivePath.empty()){
        file.open(archivePath,std::ios::binary);
        if(!file)return 0;
    }
    size_t copied=0;
    auto it=std::upper_bound(chunks.begin(),chunks.end(),offset,
        [](size_t point,const Chunk& chunk){return point<chunk.offset;});
    if(it!=chunks.begin())--it;
    for(;it!=chunks.end()&&copied<capacity;++it){
        size_t start=offset-it->offset;
        size_t count=std::min(capacity-copied,it->count-start);
        size_t bytes=count*sizeof(Vertex);
        if(it->result){
            std::memcpy(destination+copied,it->result->world.data()+start,bytes);
        }else{
            file.seekg(it->fileOffset+start*sizeof(Vertex));
            if(!file.read(reinterpret_cast<char*>(destination+copied),bytes))break;
        }
        copied+=count;
        offset+=count;
    }
    return copied;
}

bool PreviewFrame::savePcd(const std::string& path) const {
    if(!pointCount)return false;
    std::ofstream file(path,std::ios::binary);
    if(!file)return false;
    file<<"# .PCD v0.7\nVERSION 0.7\nFIELDS x y z intensity\nSIZE 4 4 4 4\nTYPE F F F F\nCOUNT 1 1 1 1\nWIDTH "<<pointCount<<"\nHEIGHT 1\nVIEWPOINT 0 0 0 1 0 0 0\nPOINTS "<<pointCount<<"\nDATA binary\n";
    std::vector<Vertex> buffer(std::min(pointCount,size_t(65536)));
    for(size_t offset=0;offset<pointCount;){
        size_t count=std::min(buffer.size(),pointCount-offset);
        if(copy(buffer.data(),offset,count)!=count)return false;
        if(!file.write(reinterpret_cast<const char*>(buffer.data()),count*sizeof(Vertex)))return false;
        offset+=count;
    }
    file.close();
    return bool(file);
}

SlamPipeline::SlamPipeline(const EngineRegistry& registry,PointFilterConfig pointFilter):registry_(registry),pointFilter_(pointFilter){auto engines=registry_.list();if(!engines.empty())selected_=engines.front().id;resetOutput();}
SlamPipeline::~SlamPipeline(){stop();}
void SlamPipeline::resetOutput(){
    ++session_;processed_=0;dropped_=0;previewDropped_=0;imuGaps_=0;
    overRangePoints_=unsupportedFarPoints_=invalidInputPoints_=0;
    error_.clear();scans_.clear();imus_.clear();results_.clear();
    std::atomic_store(&latest_,std::make_shared<const SlamResult>());
    auto empty=std::make_shared<PreviewFrame>();empty->session=session_;empty->engineId=selected_;
    std::atomic_store(&preview_,std::shared_ptr<const PreviewFrame>(std::move(empty)));
}
bool SlamPipeline::selectEngine(const std::string& id){
    std::lock_guard<std::mutex> lock(control_);if(active_||processing_.joinable()||!registry_.contains(id))return false;
    if(id!=selected_){std::lock_guard<std::mutex> in(input_);std::lock_guard<std::mutex> out(output_);selected_=id;resetOutput();}return true;
}
std::string SlamPipeline::engineId() const{std::lock_guard<std::mutex> lock(control_);return selected_;}
bool SlamPipeline::start(const std::string& archivePath,const std::string& trajectoryPath){
    stop();std::lock_guard<std::mutex> lock(control_);
    {std::lock_guard<std::mutex> in(input_);std::lock_guard<std::mutex> out(output_);resetOutput();outputClosed_=false;}
    std::unique_ptr<SlamEngine> engine;
    try{
        archivePath_=archivePath;
        if(!archivePath.empty()){
            archiveFile_.open(archivePath,std::ios::binary|std::ios::trunc);
            archiveFile_.write(reinterpret_cast<const char*>(&archiveMagic),sizeof(archiveMagic));
            archiveFile_.flush();
            trajectory_.open(trajectoryPath,std::ios::trunc);
            trajectory_.imbue(std::locale::classic());
            trajectory_<<std::setprecision(16)<<"scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms,gx_mps2,gy_mps2,gz_mps2\n";
            trajectory_.flush();
            if(!archiveFile_||!trajectory_)throw std::runtime_error("Cannot create project map or trajectory");
        }
        engine=registry_.create(selected_);
        if(!engine)throw std::runtime_error("SLAM engine is unavailable");
        {std::lock_guard<std::mutex> in(input_);drain_=false;active_=true;}
        previewing_=std::thread(&SlamPipeline::previewLoop,this);
        processing_=std::thread(&SlamPipeline::processLoop,this,std::move(engine));
        return true;
    }catch(const std::exception& e){std::lock_guard<std::mutex> out(output_);error_=e.what();}
    catch(...){std::lock_guard<std::mutex> out(output_);error_="unknown engine startup failure";}
    active_=false;
    {std::lock_guard<std::mutex> out(output_);outputClosed_=true;}
    inputReady_.notify_all();outputReady_.notify_all();
    if(processing_.joinable())processing_.join();
    if(previewing_.joinable())previewing_.join();
    return false;
}
void SlamPipeline::stop(){
    std::lock_guard<std::mutex> lock(control_);
    {std::lock_guard<std::mutex> in(input_);drain_=active_.exchange(false);}
    inputReady_.notify_all();
    if(processing_.joinable())processing_.join();
    {std::lock_guard<std::mutex> out(output_);outputClosed_=true;}outputReady_.notify_all();
    if(previewing_.joinable())previewing_.join();
    {std::lock_guard<std::mutex> out(output_);
        if(archiveFile_.is_open()){archiveFile_.close();if(!archiveFile_&&error_.empty())error_="Cannot close project map";}
        if(trajectory_.is_open()){trajectory_.close();if(!trajectory_&&error_.empty())error_="Cannot close trajectory";}
    }
    std::lock_guard<std::mutex> in(input_);scans_.clear();imus_.clear();drain_=false;
}
int SlamPipeline::openArchive(const std::string& path,const std::string& engineId){
    std::lock_guard<std::mutex> lock(control_);
    if(processing_.joinable()||!registry_.contains(engineId))return -1;
    std::ifstream file(path,std::ios::binary);
    uint32_t magic;
    if(!file.read(reinterpret_cast<char*>(&magic),sizeof(magic))||magic!=archiveMagic)return -1;
    file.seekg(0,std::ios::end);
    const auto length=file.tellg();
    file.seekg(sizeof(magic));
    auto frame=std::make_shared<PreviewFrame>();
    frame->archivePath=path;
    frame->engineId=engineId;
    bool recovered=false;
    while(file.tellg()<length){
        uint32_t header[2],footer;
        if(!file.read(reinterpret_cast<char*>(header),sizeof(header))||header[0]>replaceBlock||
                header[1]>maxBlockPoints||header[1]>std::numeric_limits<size_t>::max()-frame->pointCount){
            recovered=true;
            break;
        }
        uint64_t offset=file.tellg();
        file.seekg(uint64_t(header[1])*sizeof(Vertex),std::ios::cur);
        if(!file.read(reinterpret_cast<char*>(&footer),sizeof(footer))||footer!=committed){
            recovered=true;
            break;
        }
        addBlock(*frame,header[0]==replaceBlock,header[1],offset);
    }
    std::lock_guard<std::mutex> in(input_);
    std::lock_guard<std::mutex> out(output_);
    resetOutput();
    frame->session=session_;
    std::atomic_store(&preview_,std::shared_ptr<const PreviewFrame>(std::move(frame)));
    return recovered?1:0;
}
bool SlamPipeline::submit(const Scan& scan){
    // Common sensor-domain filter for LIVE / ordinary replay / fast PCD and
    // every engine. It runs before the scan enters registration, so far
    // isolated returns cannot pollute the map or the final PCD. The raw
    // recording (PcapRecorder) has already received the untouched packets.
    Scan filtered=scan;
    const auto filter=filterScanPoints(filtered,pointFilter_);
    std::lock_guard<std::mutex> lock(input_);if(!active_)return false;
    overRangePoints_+=filter.overRangePoints;
    unsupportedFarPoints_+=filter.unsupportedFarPoints;
    invalidInputPoints_+=filter.invalidPoints;
    if(scans_.size()>=3){scans_.pop_front();++dropped_;}
    scans_.push_back(std::move(filtered));inputReady_.notify_one();return true;
}
bool SlamPipeline::submit(ImuSample::ConstPtr imu){
    std::lock_guard<std::mutex> lock(input_);if(!active_)return false;
    if(imus_.size()>=2000){imus_.pop_front();++dropped_;}imus_.push_back(std::move(imu));inputReady_.notify_one();return true;
}
void SlamPipeline::processLoop(std::unique_ptr<SlamEngine> engine){
    PreviewFrame archive;archive.session=session_;archive.engineId=selected_;archive.archivePath=archivePath_;
    for(;;){
        Scan scan;ImuBatch batch;
        {std::unique_lock<std::mutex> lock(input_);constexpr double tolerance=1e-9;
            inputReady_.wait_for(lock,std::chrono::milliseconds(200),[&]{return !active_||(!scans_.empty()&&!imus_.empty()&&imus_.back()->time+tolerance>=scans_.front().end);});
            if(!active_&&!drain_)break;
            if(scans_.empty()||imus_.empty()||imus_.back()->time+tolerance<scans_.front().end){
                if(!active_){dropped_+=scans_.size();break;}
                continue;
            }
            scan=std::move(scans_.front());scans_.pop_front();
            while(!imus_.empty()&&imus_.front()->time<=scan.end+tolerance){batch.push_back(imus_.front());imus_.pop_front();}
        }
        if(batch.empty())continue;
        try{
            auto value=engine->process(scan,batch);
            if(!value.position.allFinite()||!value.orientation.coeffs().allFinite()||!std::isfinite(value.milliseconds)||!std::isfinite(value.scanEnd)||(value.gravityValid&&!value.gravityWorld.allFinite()))throw std::runtime_error("Non-finite SLAM result");
            for(const auto& p:value.world)if(!std::isfinite(p.x)||!std::isfinite(p.y)||!std::isfinite(p.z)||!std::isfinite(p.intensity))throw std::runtime_error("Non-finite preview point");
            const bool replace=value.cloudUpdate==SlamResult::CloudUpdate::Replace;
            const size_t count=value.world.size();
            const bool changed=replace||count;
            if(trajectory_.is_open()){
                const auto& p=value.position;
                const auto& q=value.orientation;
                // World-frame gravity for this row; 0,0,0 when the engine has no valid world yet.
                const Eigen::Vector3d g=value.gravityValid?value.gravityWorld:Eigen::Vector3d::Zero();
                trajectory_<<value.scanEnd<<','<<int(value.tracked)<<','<<p.x()<<','<<p.y()<<','<<p.z()
                    <<','<<q.x()<<','<<q.y()<<','<<q.z()<<','<<q.w()<<','<<value.imuGaps
                    <<','<<value.effective<<','<<value.milliseconds
                    <<','<<g.x()<<','<<g.y()<<','<<g.z()<<'\n';
                trajectory_.flush();
                if(!trajectory_)throw std::runtime_error("Cannot write trajectory");
            }
            if(changed&&archiveFile_.is_open()){
                if(count>maxBlockPoints)throw std::runtime_error("Project map block too large");
                uint32_t header[]={replace?replaceBlock:appendBlock,uint32_t(count)};
                archiveFile_.write(reinterpret_cast<const char*>(header),sizeof(header));
                uint64_t offset=archiveFile_.tellp();
                if(count)archiveFile_.write(reinterpret_cast<const char*>(value.world.data()),count*sizeof(Vertex));
                archiveFile_.write(reinterpret_cast<const char*>(&committed),sizeof(committed));
                archiveFile_.flush();
                if(!archiveFile_)throw std::runtime_error("Cannot write project map");
                addBlock(archive,replace,count,offset);
                std::vector<Vertex>().swap(value.world);
            }
            auto result=std::make_shared<const SlamResult>(std::move(value));
            if(changed&&!archiveFile_.is_open())addBlock(archive,replace,count,0,result);
            std::shared_ptr<const PreviewFrame> snapshot;
            if(changed){++archive.sequence;snapshot=std::make_shared<const PreviewFrame>(archive);}
            std::atomic_store(&latest_,result);
            {std::lock_guard<std::mutex> lock(output_);++processed_;imuGaps_+=result->imuGaps;if(snapshot){if(results_.size()>=8){results_.pop_front();++previewDropped_;}results_.push_back(std::move(snapshot));}}
            outputReady_.notify_one();
        }catch(const std::exception& e){std::lock_guard<std::mutex> lock(output_);error_=e.what();active_=false;break;}
        catch(...){std::lock_guard<std::mutex> lock(output_);error_="unknown engine failure";active_=false;break;}
    }
}
void SlamPipeline::previewLoop(){
    std::shared_ptr<const PreviewFrame> pending;
    auto last=std::chrono::steady_clock::now()-std::chrono::seconds(1);
    for(;;){
        bool closed;
        {std::unique_lock<std::mutex> lock(output_);auto readyPredicate=[&]{return outputClosed_||!results_.empty();};if(pending)outputReady_.wait_until(lock,last+std::chrono::milliseconds(100),readyPredicate);else outputReady_.wait_for(lock,std::chrono::milliseconds(100),readyPredicate);if(!results_.empty()){pending=results_.back();results_.clear();}closed=outputClosed_;}
        const auto now=std::chrono::steady_clock::now();
        if(pending&&(closed||now-last>=std::chrono::milliseconds(100))){
            std::atomic_store(&preview_,std::move(pending));last=now;
        }
        if(closed)break;
    }
}
PipelineStats SlamPipeline::stats() const{
    PipelineStats s;
    s.running=active_;{std::lock_guard<std::mutex> lock(input_);s.queued=scans_.size();s.inputDropped=dropped_;
        s.overRangePoints=overRangePoints_;s.unsupportedFarPoints=unsupportedFarPoints_;
        s.invalidInputPoints=invalidInputPoints_;}
    {std::lock_guard<std::mutex> lock(output_);s.engineId=selected_;s.session=session_;s.processed=processed_;s.previewDropped=previewDropped_;s.imuGaps=imuGaps_;s.error=error_;}
    s.latest=std::atomic_load(&latest_);return s;
}
std::shared_ptr<const PreviewFrame> SlamPipeline::preview() const{return std::atomic_load(&preview_);}
}
