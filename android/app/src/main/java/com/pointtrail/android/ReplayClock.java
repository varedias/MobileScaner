package com.pointtrail.android;

/** Piecewise-linear capture clock. Changing speed preserves the current capture position. */
final class ReplayClock {
    private double rate,capture;
    private long wall;
    private boolean started;
    ReplayClock(double speed){validate(speed);rate=speed;}
    private static void validate(double speed){if(!Double.isFinite(speed)||speed<=0||speed>10)throw new IllegalArgumentException("invalid replay rate");}
    synchronized void start(long now){capture=0;wall=now;started=true;}
    synchronized void rate(double speed,long now){
        validate(speed);
        if(started){capture+=(now-wall)*rate;wall=now;}
        rate=speed;
    }
    synchronized double rate(){return rate;}
    synchronized long remaining(long captureOffset,long now){return (long)((captureOffset-capture-(now-wall)*rate)/rate);}
}
