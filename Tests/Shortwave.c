#include "Receiver.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { BLOCK=65536, BYTES=26*BLOCK };
static uint8_t raw[BYTES];
// deterministic wideband dither, no recordings or external receiver required
static unsigned seed;
static float noise(void){
    seed=1664525u*seed+1013904223u;
    return (int)(seed>>16)/32768.f-1;
}
static void modulate(int shift,double hz,double strength,double depth,double hiss,double side){
    seed=7;
    for(int i=0;i<BYTES/2;i++){
        double t=(double)i/RX_RATE,phase=2*M_PI*(hz-600000*shift)*t;
        double a=strength*(1+depth*cos(2*M_PI*750*t));
        double other=phase+2*M_PI*1400*t;
        double x=a*cos(phase)+side*cos(other)+hiss*noise();
        double y=a*sin(phase)+side*sin(other)+hiss*noise();
        raw[2*i]=lrint(127.5+x);raw[2*i+1]=lrint(127.5+y);
    }
}
static AMProbe check(int shift,const char *name){
    AMProbe p;
    assert(rx_measure_am(raw,BYTES,6000,shift,&p)==0);
    printf("%s: %.1f Hz, %.1f dB, RMS %.2f%%, symmetry %.3f, %d stable, %d modulated\n",
        name,p.offset,p.prominence,p.modulation,p.coherence,p.stable,p.modulated);
    assert(p.windows==8);return p;
}
static double listen(int shift,int sync,int expect){
    Receiver *rx=rx_create(1,6000,shift,50);assert(rx);
    if(sync)rx_enable_am_sync(rx);
    double x=0,y=0,power=0;int n=0;
    for(int j=0;j<26;j++){
        rx_process(rx,raw+j*BLOCK,BLOCK);
        float v[640];rx_output(rx,v,640);
        if(j>=14)for(int k=0;k<640;k++){
            assert(isfinite(v[k]) && fabsf(v[k])<=.961f);
            double angle=2*M_PI*750*n++/RX_AUDIO;
            x+=v[k]*cos(angle);y+=v[k]*sin(angle);
            power+=v[k]*v[k];
        }
    }
    RXStatus status;rx_status(rx,&status);
    assert(status.amLocked==expect);
    if(expect){
        memset(raw,128,BYTES);
        for(int k=0;k<26;k++)rx_process(rx,raw+k*BLOCK,BLOCK);
        rx_status(rx,&status);assert(!status.amLocked);
    }
    rx_free(rx);
    double t=2*(x*x+y*y)/n;
    return 10*log10((t+1e-12)/(fmax(0,power-t)+1e-12));
}
int main(void){
    setbuf(stdout,NULL);
    AMProbe p;
    modulate(1,350,50,.35,3,0);p=check(1,"clean");
    assert(p.stable==8 && p.modulated==8 && fabsf(p.offset-350)<1);
    assert(rx_measure_am(raw,BYTES/2,6000,1,&p)==0 && p.windows==4);
    assert(rx_measure_am(raw,BYTES-1,6000,1,&p)!=0);
    assert(rx_measure_am(raw,8192,6000,1,&p)!=0);
    assert(rx_measure_am(raw,BYTES,6000,0,&p)!=0);
    assert(listen(1,1,1)>32);
    modulate(-1,-285,5,.42,21,0);p=check(-1,"weak");
    assert(p.stable>=6 && p.modulated>=3 && fabsf(p.offset+285)<2);
    double old=listen(-1,0,0),now=listen(-1,1,1);
    assert(now>old+.5);
    printf("weak AM test tone / residual %.2f -> %.2f dB\n",old,now);
    modulate(1,0,0,0,27,0);p=check(1,"noise");assert(p.stable<3);
    listen(1,1,0);
    modulate(1,0,65,0,1,0);p=check(1,"silent carrier");
    assert(p.stable==8 && !p.modulated);
    modulate(1,175,44,0,1,15);p=check(1,"single adjacent tone");
    assert(p.stable==8 && p.modulated<2);
    modulate(1,5000,51,.35,12,0);p=check(1,"adjacent station");
    assert(p.stable<3);
    puts("PASS AM carrier tracking, demodulation, fallback, spurs, noise and adjacent rejection");
}
