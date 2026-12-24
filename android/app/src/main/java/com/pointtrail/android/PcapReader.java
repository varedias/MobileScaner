package com.pointtrail.android;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Bounded streaming reader for classic PCAP Ethernet/VLAN, raw IPv4 and Linux cooked IPv4/UDP. */
final class PcapReader implements Closeable {
    static final class Datagram {
        final long captureNs;
        final int sourceIp,sourcePort,destinationPort;
        final byte[] payload;
        Datagram(long t,int ip,int sport,int dport,byte[] p){captureNs=t;sourceIp=ip;sourcePort=sport;destinationPort=dport;payload=p;}
    }
    private final DataInputStream input;
    private ByteOrder order;
    private final boolean nano;
    private final int link;
    private final long snap;
    PcapReader(File file)throws IOException {
        input=new DataInputStream(new BufferedInputStream(new FileInputStream(file),256*1024));
        try{
            byte[] h=read(24,false);int magic=ByteBuffer.wrap(h).order(ByteOrder.LITTLE_ENDIAN).getInt();
            if(magic!=0xa1b2c3d4&&magic!=0xa1b23c4d&&magic!=0xd4c3b2a1&&magic!=0x4d3cb2a1)throw new IOException("仅支持 classic PCAP；pcapng 请先转换");
            order=(magic==0xa1b2c3d4||magic==0xa1b23c4d)?ByteOrder.LITTLE_ENDIAN:ByteOrder.BIG_ENDIAN;
            nano=magic==0xa1b23c4d||magic==0x4d3cb2a1;
            ByteBuffer b=ByteBuffer.wrap(h).order(order);snap=Integer.toUnsignedLong(b.getInt(16));link=b.getInt(20);
            if(snap>16*1024*1024||snap<20)throw new IOException("无效 PCAP snaplen");
            if(link!=1&&link!=113&&link!=276&&link!=101&&link!=12)throw new IOException("不支持的 PCAP 链路类型："+link);
        }catch(IOException|RuntimeException e){input.close();throw e;}
    }
    private byte[] read(int n,boolean eof)throws IOException {
        byte[] out=new byte[n];int first=input.read();if(first<0){if(eof)return null;throw new EOFException("PCAP 数据截断");}
        out[0]=(byte)first;input.readFully(out,1,n-1);return out;
    }
    private static int be16(byte[] b,int p){return (b[p]&255)*256+(b[p+1]&255);}
    Datagram next()throws IOException {
        for(;;){
            byte[] r=read(16,true);if(r==null)return null;ByteBuffer record=ByteBuffer.wrap(r).order(order);
            long size=Integer.toUnsignedLong(record.getInt(8));if(size>snap||size>16*1024*1024)throw new IOException("PCAP 记录长度超限");
            if(size==0)continue;byte[] frame=read((int)size,false);int p=0,protocol=0x0800;
            if(link==1){if(frame.length<14)continue;protocol=be16(frame,12);p=14;int tags=0;while((protocol==0x8100||protocol==0x88a8||protocol==0x9100)&&tags++<8){if(p+4>frame.length)break;protocol=be16(frame,p+2);p+=4;}}
            else if(link==113){if(frame.length<16)continue;p=16;protocol=be16(frame,14);}
            else if(link==276){if(frame.length<20)continue;p=20;protocol=be16(frame,0);}
            if(protocol!=0x0800||p+20>frame.length||(frame[p]>>>4&15)!=4||frame[p+9]!=17)continue;
            int ihl=(frame[p]&15)*4,total=be16(frame,p+2);
            if(ihl<20||total<ihl+8||p+total>frame.length||(be16(frame,p+6)&0x3fff)!=0)continue;
            int u=p+ihl,length=be16(frame,u+4);if(length<8||ihl+length>total)continue;
            long ns=Integer.toUnsignedLong(record.getInt(0))*1_000_000_000L+Integer.toUnsignedLong(record.getInt(4))*(nano?1:1000);
            int ip=ByteBuffer.wrap(frame,p+12,4).getInt();byte[] payload=new byte[length-8];System.arraycopy(frame,u+8,payload,0,payload.length);
            return new Datagram(ns,ip,be16(frame,u),be16(frame,u+2),payload);
        }
    }
    static boolean sensor(Datagram d){return (d.sourcePort==56300||d.sourcePort==56400)&&d.payload.length>=36;}
    @Override public void close()throws IOException {input.close();}
}
