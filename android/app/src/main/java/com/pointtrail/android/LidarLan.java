package com.pointtrail.android;

import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.os.SystemClock;

import java.io.IOException;
import java.net.*;
import java.util.*;
import java.util.concurrent.ThreadLocalRandom;

/** Selects the actual LAN interface even when Android prefers mobile data for internet. */
final class LidarLan {
    static final int PORT=56000;
    static final class Link {
        final Network network;
        final Inet4Address address;
        final int prefix;
        final boolean wifi;
        Link(Network network,LinkAddress address,boolean wifi){
            this.network=network;
            this.address=(Inet4Address)address.getAddress();
            prefix=address.getPrefixLength();
            this.wifi=wifi;
        }
        String host(){return address.getHostAddress();}
        boolean contains(InetAddress peer){
            if(!(peer instanceof Inet4Address))return false;
            int mask=prefix==0?0:-1<<(32-prefix);
            return (bits(address)&mask)==(bits(peer)&mask);
        }
    }

    private final ConnectivityManager manager;
    private ConnectivityManager.NetworkCallback watcher;
    LidarLan(ConnectivityManager manager){this.manager=manager;}

    private static int bits(InetAddress address){return java.nio.ByteBuffer.wrap(address.getAddress()).getInt();}

    static Inet4Address ipv4(String value)throws IOException {
        String[] parts=value.split("\\.",-1);
        if(parts.length!=4)throw new IOException("请输入有效的 IPv4 地址");
        byte[] bytes=new byte[4];
        for(int i=0;i<4;i++){
            if(!parts[i].matches("0|[1-9][0-9]{0,2}"))throw new IOException("请输入有效的 IPv4 地址");
            int part=Integer.parseInt(parts[i]);
            if(part>255)throw new IOException("请输入有效的 IPv4 地址");
            bytes[i]=(byte)part;
        }
        Inet4Address address=(Inet4Address)InetAddress.getByAddress(bytes);
        if(bytes[0]==0||address.isLoopbackAddress()||address.isMulticastAddress()||bits(address)==-1)
            throw new IOException("请输入局域网单播 IPv4 地址");
        return address;
    }

    Link find(boolean wifi,String requestedHost,InetAddress peer)throws IOException {
        int transport=wifi?NetworkCapabilities.TRANSPORT_WIFI:NetworkCapabilities.TRANSPORT_ETHERNET;
        List<Link> matches=new ArrayList<>();
        boolean hasLink=false;
        for(Network network:manager.getAllNetworks()){
            NetworkCapabilities caps=manager.getNetworkCapabilities(network);
            LinkProperties props=manager.getLinkProperties(network);
            if(caps==null||props==null||!caps.hasTransport(transport)||caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN))continue;
            for(LinkAddress address:props.getLinkAddresses()){
                if(!(address.getAddress() instanceof Inet4Address))continue;
                Link link=new Link(network,address,wifi);
                if(!requestedHost.isEmpty()&&!requestedHost.equals(link.host()))continue;
                hasLink=true;
                if(peer==null||link.contains(peer)&&!peer.equals(link.address))matches.add(link);
            }
        }
        if(matches.isEmpty())throw new IOException(hasLink?"雷达 IP 须与手机处于同一子网且地址不同":
                "未找到"+(wifi?"已连接的 Wi‑Fi":"以太网")+" IPv4 接口，请检查系统网络设置");
        if(matches.size()>1){
            Network preferred=manager.getActiveNetwork();
            for(Link match:matches)if(match.network.equals(preferred))return match;
            throw new IOException("找到多个局域网地址，请指定手机 IPv4");
        }
        return matches.get(0);
    }

    List<String> discover(Link link)throws IOException {
        int sequence=ThreadLocalRandom.current().nextInt(1,65536);
        byte[] request=NativeBridge.discoveryRequest(sequence);
        if(request==null)throw new IOException("无法生成 Mid-360 发现请求");
        Set<String> peers=new TreeSet<>();
        try(DatagramSocket socket=new DatagramSocket(null)){
            link.network.bindSocket(socket);
            socket.setBroadcast(true);
            socket.bind(new InetSocketAddress(link.address,PORT));
            DatagramPacket probe=new DatagramPacket(request,request.length,InetAddress.getByName("255.255.255.255"),PORT);
            byte[] buffer=new byte[1400];
            DatagramPacket reply=new DatagramPacket(buffer,buffer.length);
            for(int attempt=0;attempt<2;attempt++){
                socket.send(probe);
                long deadline=SystemClock.elapsedRealtime()+700;
                while(SystemClock.elapsedRealtime()<deadline){
                    socket.setSoTimeout((int)Math.max(1,deadline-SystemClock.elapsedRealtime()));
                    reply.setLength(buffer.length);
                    try{socket.receive(reply);}catch(SocketTimeoutException e){break;}
                    InetAddress peer=reply.getAddress();
                    if(reply.getPort()==PORT&&link.contains(peer)&&!peer.equals(link.address)&&
                            NativeBridge.isMid360Discovery(buffer,reply.getLength(),sequence))peers.add(peer.getHostAddress());
                }
            }
        }
        return new ArrayList<>(peers);
    }

    void bind(Link link,Runnable lost)throws IOException {
        release();
        if(!manager.bindProcessToNetwork(link.network))throw new IOException("无法绑定选定的局域网");
        watcher=new ConnectivityManager.NetworkCallback(){
            @Override public void onLost(Network network){if(link.network.equals(network))lost.run();}
            @Override public void onLinkPropertiesChanged(Network network,LinkProperties properties){
                if(link.network.equals(network)&&!hasAddress(link,properties))lost.run();
            }
        };
        try{
            manager.registerNetworkCallback(new NetworkRequest.Builder()
                    .addTransportType(link.wifi?NetworkCapabilities.TRANSPORT_WIFI:NetworkCapabilities.TRANSPORT_ETHERNET)
                    .build(),watcher);
            if(!hasAddress(link,manager.getLinkProperties(link.network)))throw new IOException("局域网地址已变化");
        }catch(IOException|RuntimeException e){release();throw e;}
    }

    private static boolean hasAddress(Link link,LinkProperties props){
        if(props!=null)for(LinkAddress address:props.getLinkAddresses())
            if(link.address.equals(address.getAddress())&&link.prefix==address.getPrefixLength())return true;
        return false;
    }

    void release(){
        if(watcher!=null){
            try{manager.unregisterNetworkCallback(watcher);}
            catch(IllegalArgumentException ignored){}
            watcher=null;
            manager.bindProcessToNetwork(null);
        }
    }
}
