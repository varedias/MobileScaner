#pragma once
#include "engine.h"
namespace fasterlio {
/** Faster-LIO: shared IEKF/deskew front-end with upstream sparse incremental iVox. */
class Engine final:public pointtrail::SlamEngine {
public:
    explicit Engine(const fastlio::Config& config={});
    pointtrail::SlamResult process(const pointtrail::Scan&,const pointtrail::ImuBatch&) override;
private:
    std::unique_ptr<fastlio::Engine> frontend_;
};
}
