// Deterministic IQ only. The fake USB source exercises short reads and settling.
#include "Receiver.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct rtlsdr_dev {
    uint8_t *data;
    int size,pos,calls,shortAt,errorAt;
};
int rtlsdr_read_sync(rtlsdr_dev_t *dev,void *buf,int length,int *n){
    int call=++dev->calls;
    if(call==dev->errorAt)return -4;
    *n=length-(call==dev->shortAt);
    if(call==1){memset(buf,0,length);return 0;}
    assert(dev->pos+length<=dev->size);
    memcpy(buf,dev->data+dev->pos,length);
    dev->pos+=length;
    return 0;
}
static uint32_t seed;
static double noise(void){
    seed=1664525u*seed+1013904223u;
    return ((seed>>8)/8388608.0-1)*30;
}
static void fill(uint8_t *buf,int length,int center,int tones){
    seed=(unsigned)center;
    for(int i=0;i<length/2;i++){
        double t=2*M_PI*i/RX_RATE;
        double x=noise(),y=noise();
        if(tones){
            const int rf[]={531000-113,999000+57,1602000+183};
            double amps[]={0.46,12*(1+0.48*cos(800*t)),8};
            for(int j=0;j<3;j++){
                double a=t*(rf[j]-center);
                x+=amps[j]*cos(a);y+=amps[j]*sin(a);
            }
        }
        buf[2*i]=lrint(127.5+x);
        buf[2*i+1]=lrint(127.5+y);
    }
}
static int compare(const void *a,const void *b){
    float x=*(const float *)a,y=*(const float *)b;
    return (x>y)-(x<y);
}
static float coarse(const uint8_t *buf,int center){
    float spec[RX_FFT],ref[62],peak=-200;
    rx_spectrum(buf,8,spec);
    int bin=RX_FFT/2+lrint((531000-center)*(double)RX_FFT/RX_RATE);
    for(int i=-2;i<=2;i++)peak=fmaxf(peak,spec[bin+i]);
    for(int i=0;i<31;i++){ref[2*i]=spec[bin+10+i];ref[2*i+1]=spec[bin-10-i];}
    qsort(ref,62,sizeof(float),compare);
    return peak-ref[31];
}
static void check(int deep){
    int bytes=rx_mw_bytes(deep);
    uint8_t *buf=malloc(bytes);assert(buf);
    MWPeak peaks[120];
    const int centers[]={984200,1130200,1174800,968500,1039200,1094100};
    int count=deep?6:3,old=0,found=0,noiseVotes[120]={0};
    float threshold=deep?8:10,lowest=100,highest=-100;
    for(int i=0;i<count;i++){
        int center=centers[i];
        fill(buf,bytes,center,1);
        float score=coarse(buf,center);
        highest=fmaxf(highest,score);
        old+=score>=threshold;
        assert(rx_measure_mw(buf,bytes,deep,center,531000,120,peaks)==0);
        assert(fabsf(peaks[0].offset+113)<5);
        assert(fabsf(peaks[52].offset-57)<2);
        assert(fabsf(peaks[119].offset-183)<2);
        lowest=fminf(lowest,peaks[0].prominence);
        found+=peaks[0].prominence>=threshold;
        fill(buf,bytes,center,0);
        assert(rx_measure_mw(buf,bytes,deep,center,531000,120,peaks)==0);
        for(int j=0;j<120;j++){
            assert(isfinite(peaks[j].prominence));
            if(peaks[j].prominence>=threshold)noiseVotes[j]++;
        }
    }
    printf("MW %s weak 531 kHz, coarse %d/%d (max %.1f dB), integrated %d/%d (min %.1f dB)\n",
           deep?"deep":"precise",old,count,highest,found,count,lowest);
    assert(old<(deep?3:2) && found==count);
    int possible=0;
    for(int j=0;j<120;j++)possible+=noiseVotes[j]>=(deep?3:2);
    printf("MW pure noise on %d channels, %d possible before offset checks\n",120,possible);
    assert(possible==0);
    AMProbe am;
    fill(buf,bytes,1599000,1);
    rtlsdr_dev_t dev={.data=buf,.size=bytes};
    assert(!rx_capture_mw(&dev,deep,1599000,999000,1,peaks,9000,&am));
    assert(dev.pos==bytes && fabsf(peaks[0].offset-57)<2);
    assert(am.stable==am.windows && am.modulated>=2 && am.coherence>.1);
    assert(am.windows==(deep?8:4));
    dev=(rtlsdr_dev_t){.data=buf,.size=bytes,.shortAt=3};
    assert(rx_capture_mw(&dev,deep,1599000,999000,1,peaks,9000,&am)==RX_SHORT_READ);
    dev=(rtlsdr_dev_t){.data=buf,.size=bytes,.errorAt=2};
    assert(rx_capture_mw(&dev,deep,1599000,999000,1,peaks,9000,&am)==-4);
    assert(rx_measure_mw(buf,bytes-1,deep,984200,531000,120,peaks)!=0);
    assert(rx_measure_mw(buf,bytes,deep,984200,531000,121,peaks)!=0);
    assert(rx_measure_mw(buf,bytes,deep,984200,531001,120,peaks)!=0);
    assert(rx_measure_mw(buf,bytes,deep,0,531000,120,peaks)!=0);
    assert(rx_measure_mw(NULL,bytes,deep,984200,531000,120,peaks)!=0);
    free(buf);
}
int main(void){
    setbuf(stdout,NULL);
    check(0);check(1);
    puts("PASS MW band edges, weak carrier, AM modulation, noise, independent retune, malformed input and fake USB failures");
}
