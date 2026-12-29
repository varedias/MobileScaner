#include "runtime.h"
#include "livox_lidar_api.h"
#include <fstream>
#include <sstream>
#include <iomanip>
#include <locale>

namespace pointtrail {
namespace {
void onPoint(uint32_t h,uint8_t,LivoxLidarEthernetPacket* p,void* ctx){if(p)static_cast<Runtime*>(ctx)->ingest(h,reinterpret_cast<uint8_t*>(p),p->length,false);}
void onImu(uint32_t h,uint8_t,LivoxLidarEthernetPacket* p,void* ctx){if(p)static_cast<Runtime*>(ctx)->ingest(h,reinterpret_cast<uint8_t*>(p),p->length,true);}
void onCommand(livox_status status,uint32_t,LivoxLidarAsyncControlResponse* r,void* ctx){if(status!=kLivoxLidarStatusSuccess||!r||r->ret_code)static_cast<Runtime*>(ctx)->commandResult("雷达命令失败，请检查网络和固件");}
void onInfo(uint32_t h,const LivoxLidarInfo* info,void* ctx){if(!info||info->dev_type!=kLivoxLidarTypeMid360||!static_cast<Runtime*>(ctx)->acknowledgeDevice(h,std::string(info->sn,strnlen(info->sn,sizeof(info->sn)))))return;SetLivoxLidarPclDataType(h,kLivoxLidarCartesianCoordinateHighData,onCommand,ctx);EnableLivoxLidarImuData(h,onCommand,ctx);SetLivoxLidarWorkMode(h,kLivoxLidarNormal,onCommand,ctx);}
std::string quoted(const std::string& value){std::string out="\"";for(unsigned char c:value){if(c=='"'||c=='\\'){out+='\\';out+=char(c);}else if(c=='\n')out+="\\n";else if(c=='\r')out+="\\r";else if(c=='\t')out+="\\t";else if(c>=32)out+=char(c);}return out+'"';}
}
Runtime::~Runtime(){stop();}
bool Runtime::selectEngine(const std::string& id){std::lock_guard<std::mutex> lock(lifecycle_);if(running_)return false;return pipeline_.selectEngine(id);}
void Runtime::resetInput(uint32_t handle,bool demo){
    std::lock_guard<std::mutex> lock(inputMutex_);
    assembler_=fastlio::ScanAssembler{};
    pending_.clear();
    hasOrigin_=deviceReady_=reorderEnabled_=false;
    origin_=lastPointNs_=lastImuNs_=newestNs_=newestPointNs_=newestImuNs_=0;
    timeType_=pendingClockType_=-1;
    lastPointSequence_=0;
    packets_=imuPackets_=invalid_=crcWarnings_=duplicates_=duplicatePoints_=outOfOrder_=reordered_=0;
    receivedPoints_=receivedImu_=receivedBytes_=0;
    expectedHandle_=handle;
    demo_=demo;
    lastPointArrival_=lastImuArrival_=monotonicSeconds();
    message_=demo?"合成数据演示（不是实机精度验证）":"等待雷达；首次连接请保持静止";
    command_.clear();
    serial_.clear();
}
bool Runtime::start(const std::string& path,uint32_t handle,const std::string& map,
                    const std::string& trajectory,const std::string& pcap,uint32_t destination){
    stop();std::lock_guard<std::mutex> life(lifecycle_);resetInput(handle,false);
    if(!pipeline_.start(map,trajectory))return false;
    if(!recorder_.start(pcap,destination)){pipeline_.stop();std::lock_guard<std::mutex> lock(inputMutex_);message_="无法创建实时录包";return false;}
    {std::lock_guard<std::mutex> lock(inputMutex_);reorderEnabled_=!map.empty();}
    running_=true;DisableLivoxSdkConsoleLogger();
    if(!LivoxLidarSdkInit(path.c_str())){LivoxLidarSdkUninit();running_=false;recorder_.stop();pipeline_.stop();std::lock_guard<std::mutex> lock(inputMutex_);message_="SDK 初始化失败：检查手机 IP、端口及配置";return false;}
    sdk_=true;SetLivoxLidarPointCloudCallBack(onPoint,this);SetLivoxLidarImuDataCallback(onImu,this);SetLivoxLidarInfoChangeCallback(onInfo,this);return true;
}
bool Runtime::startDemo(){stop();std::lock_guard<std::mutex> life(lifecycle_);resetInput(0,true);recorder_.start({},0);if(!pipeline_.start())return false;running_=true;source_=std::thread(&Runtime::demo,this);return true;}
bool Runtime::startIngest(const std::string& map,const std::string& trajectory){
    stop();std::lock_guard<std::mutex> life(lifecycle_);resetInput(0,false);
    if(!pipeline_.start(map,trajectory))return false;
    if(!recorder_.start({},0)){pipeline_.stop();return false;}
    {std::lock_guard<std::mutex> lock(inputMutex_);reorderEnabled_=!map.empty();message_="实时采集建图中，等待采集数据";}
    external_=true;running_=true;return true;
}
void Runtime::stop(){
    std::lock_guard<std::mutex> life(lifecycle_);
    running_=false;external_=false;
    if(sdk_.exchange(false))LivoxLidarSdkUninit();
    if(source_.joinable())source_.join();
    {std::lock_guard<std::mutex> lock(inputMutex_);
        if(pipeline_.running())releasePending(true);
        pending_.clear();
    }
    recorder_.stop();
    pipeline_.stop();
}
int Runtime::openArchive(const std::string& map,const std::string& engineId){
    stop();
    std::lock_guard<std::mutex> life(lifecycle_);
    int result=pipeline_.openArchive(map,engineId);
    if(result>=0){
        resetInput(0,false);
        recorder_.start({},0);
        std::lock_guard<std::mutex> lock(inputMutex_);
        message_=result?"已打开工程点云，跳过未提交的末尾区块":"已打开工程点云";
    }
    return result;
}
void Runtime::commandResult(const std::string& text){std::lock_guard<std::mutex> lock(inputMutex_);command_=text;}
bool Runtime::acknowledgeDevice(uint32_t handle,const std::string& serial){
    std::lock_guard<std::mutex> lock(inputMutex_);
    if(!running_||handle!=expectedHandle_||deviceReady_)return false;
    deviceReady_=true;
    serial_=serial;
    command_="Mid-360 已确认目标 IP/端口配置，正在启用点云与 IMU";
    return true;
}
void Runtime::ingest(uint32_t h,const uint8_t* bytes,size_t size,bool imu){
    if(!running_||h!=expectedHandle_)return;
    recorder_.submit(h,bytes,size,imu);
    fastlio::Packet packet;std::string error;
    bool valid=fastlio::decodePacket(bytes,size,packet,error)&&packet.isImu==imu;
    std::lock_guard<std::mutex> lock(inputMutex_);
    if(imu)++receivedImu_;else ++receivedPoints_;
    receivedBytes_+=size;
    if(!valid){++invalid_;return;}
    if(!pipeline_.running())return;
    if(!reorderEnabled_){accept(packet,false);return;}
    if(pendingClockType_<0)pendingClockType_=packet.timeType;
    if(pendingClockType_!=packet.timeType){++invalid_;command_="雷达时钟类型变化，请重新开始";return;}
    auto& newestStream=imu?newestImuNs_:newestPointNs_;
    bool reordered=packet.ns<newestStream;
    newestStream=std::max(newestStream,packet.ns);
    newestNs_=std::max(newestNs_,packet.ns);
    pending_.emplace(packet.ns,PendingPacket{std::move(packet),reordered});
    releasePending(false);
}

void Runtime::releasePending(bool flush){
    constexpr uint64_t windowNs=20'000'000;
    constexpr size_t maxPackets=256;
    while(!pending_.empty()){
        auto first=pending_.begin();
        if(!flush&&pending_.size()<=maxPackets&&newestNs_-first->first<windowNs)break;
        accept(first->second.packet,first->second.reordered);
        pending_.erase(first);
    }
}

void Runtime::accept(const fastlio::Packet& packet,bool reordered){
    if(!hasOrigin_){origin_=packet.ns;hasOrigin_=true;timeType_=packet.timeType;}
    if(timeType_!=packet.timeType){++invalid_;command_="雷达时钟类型变化，请重新开始";return;}
    if(packet.ns<origin_){++invalid_;++outOfOrder_;return;}
    const auto last=packet.isImu?lastImuNs_:lastPointNs_;
    const auto accepted=packet.isImu?imuPackets_:packets_;
    if(accepted&&packet.ns<last){++invalid_;++outOfOrder_;return;}
    if(accepted&&packet.ns==last){
        if(packet.isImu){++invalid_;++duplicates_;return;}
        if(reorderEnabled_&&packet.sequence==lastPointSequence_){++invalid_;++duplicatePoints_;return;}
    }
    if(reordered)++reordered_;
    if(packet.isImu){if(packet.crcWarning)++crcWarnings_;lastImuNs_=packet.ns;lastImuArrival_=monotonicSeconds();++imuPackets_;auto sample=std::make_shared<ImuSample>(packet.imu);sample->time=double(packet.ns-origin_)*1e-9;pipeline_.submit(std::move(sample));}
    else{lastPointNs_=packet.ns;lastPointSequence_=packet.sequence;lastPointArrival_=monotonicSeconds();++packets_;for(auto& scan:assembler_.add(packet,origin_))pipeline_.submit(scan);}
}
void Runtime::demo(){
    constexpr double period=.1;
    for(int frame=0;running_&&pipeline_.running();++frame){
        // Synthetic input may wait for processing; live/PCAP input keeps its real timing and drop counters.
        while(running_&&pipeline_.stats().queued>=1)std::this_thread::sleep_for(std::chrono::milliseconds(2));if(!running_)break;
        double wall=monotonicSeconds();Scan scan;scan.begin=frame*period;scan.end=scan.begin+period;
        // Compact room: dense plane neighborhoods without exceeding the point-update budget.
        for(int side=0;side<6;++side)for(int i=0;i<32;++i)for(int j=0;j<24;++j){float u=-2+4.f*i/31,v=-1.5f+3.f*j/23;Point p;if(side<2){p.x=side?3:-3;p.y=u;p.z=v;}else if(side<4){p.x=u;p.y=side==2?-2.5f:2.5f;p.z=v;}else{p.x=u;p.y=v;p.z=side==4?-1.5f:2.5f;}p.intensity=40+side*30;p.curvature=float(scan.cloud->size())/(6*32*24)*100;scan.cloud->points.push_back(p);}
        for(int i=0;i<20;++i){auto imu=std::make_shared<ImuSample>();imu->time=scan.begin+(i+1)*.005;imu->linear_acceleration.z=9.81;pipeline_.submit(std::move(imu));}pipeline_.submit(scan);
        double wait=period-(monotonicSeconds()-wall);if(wait>0)std::this_thread::sleep_for(std::chrono::duration<double>(wait));
    }
}
std::string Runtime::status() const{
    auto stats=pipeline_.stats();auto result=stats.latest;uint64_t points,imus,invalid,crcWarnings;double pa,ia;bool demo;std::string message,command;
    {std::lock_guard<std::mutex> lock(inputMutex_);points=packets_;imus=imuPackets_;invalid=invalid_;crcWarnings=crcWarnings_;pa=lastPointArrival_;ia=lastImuArrival_;demo=demo_;message=message_;command=command_;}
    std::ostringstream out;out.imbue(std::locale::classic());if(!stats.running&&message!="尚未开始")out<<"已停止 · ";
    bool ps=(sdk_||external_)&&stats.running&&monotonicSeconds()-pa>3,is=(sdk_||external_)&&stats.running&&monotonicSeconds()-ia>3;
    if(!stats.error.empty())out<<"引擎错误："<<stats.error;
    else if(ps||is)out<<"超过 3 秒未收到"<<(ps?"点云":"")<<(ps&&is?"和":"")<<(is?"IMU":"")<<"，地图未更新；检查连接后重新开始";
    else if(stats.processed)out<<(demo?"演示 · ":"")<<result->status;else out<<message;
    out<<"\n地图 "<<result->mapPoints<<" 点  匹配 "<<result->effective<<"  "<<std::fixed<<std::setprecision(1)<<result->milliseconds<<" ms\n位置 "<<std::setprecision(2)<<result->position.transpose();
    if(result->scanEnd>=0)out<<"  时间 "<<std::setprecision(3)<<result->scanEnd<<" s";
    out<<"\n点云包 "<<points<<"  IMU "<<imus<<"  无效 "<<invalid<<"  丢弃 "<<stats.inputDropped<<"  队列 "<<stats.queued;
    auto frame=preview();out<<"\n完整点云 "<<frame->pointCount<<" 点";out<<"\n引擎 "<<stats.engineId<<"  已处理 "<<stats.processed<<"  预览跳帧 "<<stats.previewDropped<<"  会话 "<<frame->session<<" / "<<frame->sequence;
    const uint64_t filtered=stats.overRangePoints+stats.unsupportedFarPoints+stats.invalidInputPoints;
    if(filtered)out<<"\n回波过滤 "<<filtered<<" 点（超量程 "<<stats.overRangePoints<<" · 远端孤立 "<<stats.unsupportedFarPoints<<" · 无效 "<<stats.invalidInputPoints<<"）";
    if(crcWarnings)out<<"\nIMU CRC 警告 "<<crcWarnings<<"（校验不匹配，兼容使用）";if(stats.imuGaps)out<<"\nIMU 间隙 "<<stats.imuGaps<<"（50–250 ms，继续处理）";if(!command.empty())out<<'\n'<<command;return out.str();
}
std::string Runtime::telemetryJson() const{
    auto stats=pipeline_.stats();auto r=stats.latest;uint64_t crcWarnings;bool stalled;
    // Orientation (x,y,z,w) and world-frame gravity (m/s^2, pointing down) of the latest
    // result. Before the first result SlamPipeline::resetOutput holds a default-constructed
    // SlamResult, so orientation is the identity and gravity is zero / invalid.
    const bool gravityValid=r->gravityValid&&r->gravityWorld.allFinite();
    const Eigen::Vector3d gravity=gravityValid?r->gravityWorld:Eigen::Vector3d::Zero();
    Eigen::Quaterniond orientation=r->orientation;
    if(!orientation.coeffs().allFinite())orientation=Eigen::Quaterniond::Identity();
    std::ostringstream out;out.imbue(std::locale::classic());out<<std::setprecision(16);
    {std::lock_guard<std::mutex> lock(inputMutex_);
        crcWarnings=crcWarnings_;
        stalled=(sdk_||external_)&&stats.running&&(monotonicSeconds()-lastPointArrival_>3||monotonicSeconds()-lastImuArrival_>3);
        out<<"{\"pointReceived\":"<<receivedPoints_<<",\"imuReceived\":"<<receivedImu_
           <<",\"pointAccepted\":"<<packets_<<",\"imuAccepted\":"<<imuPackets_
           <<",\"receivedPayloadBytes\":"<<receivedBytes_<<",\"invalid\":"<<invalid_
           <<",\"imuDuplicateTimestamps\":"<<duplicates_<<",\"pointDuplicatePackets\":"<<duplicatePoints_
           <<",\"outOfOrder\":"<<outOfOrder_<<",\"reordered\":"<<reordered_<<",\"pendingPackets\":"<<pending_.size()
           <<",\"clockType\":"<<timeType_<<",\"clockOriginNs\":"<<quoted(std::to_string(origin_))
           <<",\"destinationAcknowledged\":"<<(deviceReady_?"true":"false")<<",\"deviceSerial\":"<<quoted(serial_)
           <<",\"pointSilenceMs\":"<<uint64_t(std::max(0.,monotonicSeconds()-lastPointArrival_)*1000)
           <<",\"imuSilenceMs\":"<<uint64_t(std::max(0.,monotonicSeconds()-lastImuArrival_)*1000)
           <<",\"command\":"<<quoted(command_);
    }
    out<<",\"inputDropped\":"<<stats.inputDropped<<",\"queuedScans\":"<<stats.queued
       <<",\"overRangePoints\":"<<stats.overRangePoints
       <<",\"unsupportedFarPoints\":"<<stats.unsupportedFarPoints
       <<",\"invalidInputPoints\":"<<stats.invalidInputPoints
       <<",\"filteredPoints\":"<<(stats.overRangePoints+stats.unsupportedFarPoints+stats.invalidInputPoints)
       <<",\"recordedPackets\":"<<recorder_.written<<",\"recordingDropped\":"<<recorder_.dropped
       <<",\"recordingFailed\":"<<(recorder_.failed?"true":"false")
       <<",\"scanSeconds\":"<<r->scanEnd<<",\"position\":["<<r->position.x()<<','<<r->position.y()<<','<<r->position.z()<<']'
       <<",\"orientation\":["<<orientation.x()<<','<<orientation.y()<<','<<orientation.z()<<','<<orientation.w()<<']'
       <<",\"gravityWorld\":["<<gravity.x()<<','<<gravity.y()<<','<<gravity.z()<<']'
       <<",\"gravityValid\":"<<(gravityValid?"true":"false")
       <<",\"crcWarnings\":"<<crcWarnings<<",\"imuGaps\":"<<stats.imuGaps<<",\"totalPoints\":"<<preview()->pointCount
       <<",\"engineId\":"<<quoted(preview()->engineId)<<",\"running\":"<<(stats.running?"true":"false")
       <<",\"tracked\":"<<(r->tracked?"true":"false")<<",\"stalled\":"<<(stalled?"true":"false")
       <<",\"mapPoints\":"<<r->mapPoints<<",\"matches\":"<<r->effective<<",\"milliseconds\":"<<r->milliseconds
       <<",\"processed\":"<<stats.processed<<",\"previewDropped\":"<<stats.previewDropped<<",\"session\":"<<stats.session
       <<",\"error\":"<<quoted(stats.error)<<",\"status\":"<<quoted(status())<<"}";
    return out.str();
}
std::string Runtime::enginesJson() const{std::string out="[";for(const auto& engine:builtInEngines().list()){if(out.size()>1)out+=',';out+="{\"id\":"+quoted(engine.id)+",\"name\":"+quoted(engine.name)+",\"description\":"+quoted(engine.description)+",\"matchLabel\":"+quoted(engine.matchLabel)+"}";}return out+"]";}
bool Runtime::savePcd(const std::string& path) const{
    return preview()->savePcd(path);
}
}
