#include "runtime.h"
#include <jni.h>
#include <cstring>
#include <arpa/inet.h>
#include "comm/comm_port.h"
#include "comm/define.h"
#include "livox_lidar_def.h"
namespace {
pointtrail::Runtime runtime;
std::string utf(JNIEnv* e,jstring s){if(!s)return {};const char* c=e->GetStringUTFChars(s,nullptr);if(!c)return {};std::string out(c);e->ReleaseStringUTFChars(s,c);return out;}
}
extern "C" {
JNIEXPORT jboolean JNICALL Java_com_pointtrail_android_NativeBridge_start(JNIEnv* e,jclass,jstring path,jstring ip){auto address=utf(e,ip);in_addr a{};if(inet_pton(AF_INET,address.c_str(),&a)!=1)return false;return runtime.start(utf(e,path),a.s_addr);}
JNIEXPORT jboolean JNICALL Java_com_pointtrail_android_NativeBridge_demo(JNIEnv*,jclass){return runtime.startDemo();}
JNIEXPORT jboolean JNICALL Java_com_pointtrail_android_NativeBridge_startIngest(JNIEnv* e,jclass,jstring map,jstring trajectory){
    return runtime.startIngest(utf(e,map),utf(e,trajectory));
}
JNIEXPORT void JNICALL Java_com_pointtrail_android_NativeBridge_ingest(JNIEnv* e,jclass,jint handle,jbyteArray data,jint size,jboolean imu){
    if(!data||size<=0)return;
    jbyte* bytes=e->GetByteArrayElements(data,nullptr);if(!bytes)return;
    runtime.ingest(uint32_t(handle),reinterpret_cast<const uint8_t*>(bytes),size_t(size),imu==JNI_TRUE);
    e->ReleaseByteArrayElements(data,bytes,JNI_ABORT);
}
JNIEXPORT jboolean JNICALL Java_com_pointtrail_android_NativeBridge_startProject(JNIEnv* e,jclass,jstring path,jstring ip,jstring map,jstring trajectory,jstring raw,jstring host){
    in_addr source{},destination{};
    if(inet_pton(AF_INET,utf(e,ip).c_str(),&source)!=1||inet_pton(AF_INET,utf(e,host).c_str(),&destination)!=1)return false;
    return runtime.start(utf(e,path),source.s_addr,utf(e,map),utf(e,trajectory),utf(e,raw),destination.s_addr);
}
JNIEXPORT jint JNICALL Java_com_pointtrail_android_NativeBridge_openArchive(JNIEnv* e,jclass,jstring map,jstring engine){
    return runtime.openArchive(utf(e,map),utf(e,engine));
}
JNIEXPORT jbyteArray JNICALL Java_com_pointtrail_android_NativeBridge_discoveryRequest(JNIEnv* e,jclass,jint sequence){
    using namespace livox::lidar;
    CommPacket packet{};
    uint8_t payload=0;
    packet.data=&payload;
    packet.protocol=kLidarSdk;
    packet.seq_num=uint32_t(sequence);
    packet.cmd_id=kCommandIDLidarSearch;
    packet.cmd_type=kCommandTypeCmd;
    packet.sender_type=kHostSend;
    uint8_t bytes[kMaxCommandBufferSize]{};
    uint32_t length=0;
    CommPort codec;
    if(codec.Pack(bytes,sizeof(bytes),&length,packet)!=0||!length)return nullptr;
    auto out=e->NewByteArray(length);
    if(out)e->SetByteArrayRegion(out,0,length,reinterpret_cast<jbyte*>(bytes));
    return out;
}
JNIEXPORT jboolean JNICALL Java_com_pointtrail_android_NativeBridge_isMid360Discovery(JNIEnv* e,jclass,jbyteArray response,jint length,jint sequence){
    using namespace livox::lidar;
    uint8_t bytes[kMaxCommandBufferSize]{};
    if(!response||length<48||length>jint(sizeof(bytes))||length>e->GetArrayLength(response))return false;
    e->GetByteArrayRegion(response,0,length,reinterpret_cast<jbyte*>(bytes));
    if((uint16_t(bytes[2])|(uint16_t(bytes[3])<<8))!=length)return false;
    CommPort codec;
    CommPacket packet{};
    if(!codec.ParseCommStream(bytes,length,&packet)||packet.cmd_id!=kCommandIDLidarSearch||
            packet.cmd_type!=kCommandTypeAck||packet.sender_type!=kLidarSend||
            packet.seq_num!=uint32_t(sequence)||packet.data_len<24)return false;
    return packet.data[0]==0&&packet.data[1]==kLivoxLidarTypeMid360;
}
JNIEXPORT void JNICALL Java_com_pointtrail_android_NativeBridge_stop(JNIEnv*,jclass){runtime.stop();}
JNIEXPORT jboolean JNICALL Java_com_pointtrail_android_NativeBridge_selectEngine(JNIEnv* e,jclass,jstring id){return runtime.selectEngine(utf(e,id));}
JNIEXPORT jstring JNICALL Java_com_pointtrail_android_NativeBridge_engines(JNIEnv* e,jclass){auto s=runtime.enginesJson();return e->NewStringUTF(s.c_str());}
JNIEXPORT jstring JNICALL Java_com_pointtrail_android_NativeBridge_telemetry(JNIEnv* e,jclass){auto s=runtime.telemetryJson();return e->NewStringUTF(s.c_str());}
JNIEXPORT jstring JNICALL Java_com_pointtrail_android_NativeBridge_status(JNIEnv* e,jclass){auto s=runtime.status();return e->NewStringUTF(s.c_str());}
JNIEXPORT jint JNICALL Java_com_pointtrail_android_NativeBridge_copyPoints(JNIEnv* e,jclass,jobject buffer){auto* dst=e->GetDirectBufferAddress(buffer);auto bytes=e->GetDirectBufferCapacity(buffer);if(!dst||bytes<0)return 0;auto frame=runtime.preview();size_t n=std::min(frame->pointCount,size_t(bytes)/sizeof(pointtrail::Vertex));if(n)frame->copy(static_cast<pointtrail::Vertex*>(dst),0,n);return n;}
JNIEXPORT jlongArray JNICALL Java_com_pointtrail_android_NativeBridge_readPreview(JNIEnv* e,jclass,jobject buffer,jlong session,jlong sequence){auto* dst=e->GetDirectBufferAddress(buffer);auto bytes=e->GetDirectBufferCapacity(buffer);if(!dst||bytes<0)return nullptr;auto frame=runtime.preview();size_t n=std::min(frame->pointCount,size_t(bytes)/sizeof(pointtrail::Vertex));if(n&&(jlong(frame->session)!=session||jlong(frame->sequence)!=sequence))frame->copy(static_cast<pointtrail::Vertex*>(dst),0,n);jlong fields[]={jlong(frame->session),jlong(frame->sequence),jlong(n)};auto out=e->NewLongArray(3);if(out)e->SetLongArrayRegion(out,0,3,fields);return out;}
JNIEXPORT jboolean JNICALL Java_com_pointtrail_android_NativeBridge_save(JNIEnv* e,jclass,jstring path){return runtime.savePcd(utf(e,path));}
JNIEXPORT jlongArray JNICALL Java_com_pointtrail_android_NativeBridge_readPreviewChunk(JNIEnv* e,jclass,jobject buffer,jlong session,jlong revision,jlong offset){
    auto* dst=e->GetDirectBufferAddress(buffer);auto bytes=e->GetDirectBufferCapacity(buffer);if(!dst||bytes<0||offset<0)return nullptr;
    auto frame=runtime.preview();size_t begin=jlong(frame->session)==session&&jlong(frame->revision)==revision?size_t(offset):0;
    if(begin>frame->pointCount)begin=0;
    size_t n=frame->copy(static_cast<pointtrail::Vertex*>(dst),begin,size_t(bytes)/sizeof(pointtrail::Vertex));
    jlong fields[]={jlong(frame->session),jlong(frame->sequence),jlong(n),jlong(frame->revision),jlong(begin),jlong(frame->pointCount)};
    auto out=e->NewLongArray(6);if(out)e->SetLongArrayRegion(out,0,6,fields);return out;
}
}
