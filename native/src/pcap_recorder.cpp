#include "pcap_recorder.h"
#include <chrono>
#include <cstring>

namespace pointtrail {
bool PcapRecorder::start(const std::string& path,uint32_t destination){
    stop();
    written=0;
    dropped=0;
    failed=false;
    if(path.empty())return true;
    destination_=destination;
    file_.open(path,std::ios::binary|std::ios::trunc);
    const uint32_t header[]={0xa1b2c3d4,0x00040002,0,0,65535,101};
    file_.write(reinterpret_cast<const char*>(header),sizeof(header));
    file_.flush();
    if(!file_){failed=true;return false;}
    accepting_=true;
    try{thread_=std::thread(&PcapRecorder::writeLoop,this);}
    catch(...){stop();failed=true;return false;}
    return true;
}

void PcapRecorder::submit(uint32_t source,const uint8_t* data,size_t size,bool imu){
    std::lock_guard<std::mutex> lock(mutex_);
    if(!accepting_){
        if(failed)++dropped;
        return;
    }
    constexpr size_t maxBytes=8*1024*1024;
    if(size>65507||queuedBytes_+size>maxBytes){++dropped;return;}
    using namespace std::chrono;
    auto us=duration_cast<microseconds>(system_clock::now().time_since_epoch()).count();
    try{
        queue_.push_back({uint32_t(us/1000000),uint32_t(us%1000000),source,imu,{data,data+size}});
        queuedBytes_+=size;
        ready_.notify_one();
    }catch(const std::bad_alloc&){++dropped;}
}

void PcapRecorder::stop(){
    {std::lock_guard<std::mutex> lock(mutex_);accepting_=false;}
    ready_.notify_one();
    if(thread_.joinable())thread_.join();
    if(file_.is_open()){file_.close();if(!file_)failed=true;}
}

void PcapRecorder::writeLoop(){
    for(;;){
        Entry entry{};
        {
            std::unique_lock<std::mutex> lock(mutex_);
            ready_.wait(lock,[&]{return !queue_.empty()||!accepting_;});
            if(queue_.empty())break;
            entry=std::move(queue_.front());
            queue_.pop_front();
            queuedBytes_-=entry.payload.size();
        }
        uint32_t total=28+entry.payload.size();
        uint32_t record[]={entry.seconds,entry.micros,total,total};
        uint8_t headers[28]={0x45,0,0,0,0,0,0,0,64,17};
        auto be16=[&](int offset,uint16_t value){
            headers[offset]=uint8_t(value>>8);
            headers[offset+1]=uint8_t(value);
        };
        be16(2,total);
        std::memcpy(headers+12,&entry.source,4);
        std::memcpy(headers+16,&destination_,4);
        uint32_t checksum=0;
        for(int i=0;i<20;i+=2)checksum+=(uint16_t(headers[i])<<8)|headers[i+1];
        while(checksum>>16)checksum=(checksum&65535)+(checksum>>16);
        be16(10,uint16_t(~checksum));
        be16(20,entry.imu?56400:56300);
        be16(22,entry.imu?56401:56301);
        be16(24,total-20);
        file_.write(reinterpret_cast<const char*>(record),sizeof(record));
        file_.write(reinterpret_cast<const char*>(headers),sizeof(headers));
        file_.write(reinterpret_cast<const char*>(entry.payload.data()),entry.payload.size());
        if(!file_){
            std::lock_guard<std::mutex> lock(mutex_);
            failed=true;
            accepting_=false;
            dropped+=1+queue_.size();
            queue_.clear();
            queuedBytes_=0;
            break;
        }
        ++written;
    }
}
}
