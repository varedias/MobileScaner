#pragma once
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <fstream>
#include <mutex>
#include <thread>
#include <vector>

namespace pointtrail {
/** Records SDK-delivered datagrams. The IP and UDP headers are reconstructed. */
class PcapRecorder {
public:
    ~PcapRecorder(){stop();}
    bool start(const std::string& path,uint32_t destination);
    void submit(uint32_t source,const uint8_t* data,size_t size,bool imu);
    void stop();
    std::atomic<uint64_t> written{0},dropped{0};
    std::atomic<bool> failed{false};
private:
    struct Entry {
        uint32_t seconds,micros,source;
        bool imu;
        std::vector<uint8_t> payload;
    };
    void writeLoop();
    std::mutex mutex_;
    std::condition_variable ready_;
    std::deque<Entry> queue_;
    size_t queuedBytes_=0;
    uint32_t destination_=0;
    bool accepting_=false;
    std::ofstream file_;
    std::thread thread_;
};
}
