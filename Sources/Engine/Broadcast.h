// Private FM multiplex decoder. All state belongs to one DSP worker.
#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <math.h>
#include <string.h>

typedef struct {
    float prevI,prevQ;
    uint32_t block[4];
    uint16_t pi,psMask,rtMask;
    int type;
    char ps[9],candidate[9],rt[65];
} RDSPhase;

typedef struct {
    double phase;
    float pilotI,pilotQ,blend,roughness,previous,prior,quiet;
    float sliceI[16],sliceQ[16],filteredDiff,dcDiff,prevDiff,soft[2];
    int slot;
    bool mono,reduce;
    RDSPhase bits[16];
    uint16_t pi;
    char name[9],text[65];
} Broadcast;

static uint32_t syndrome(uint32_t v){
    for(int i=25;i>=10;i--)if(v & (1u<<i))v^=0x5b9u<<(i-10);
    return v;
}
static char safe_char(int c){return c>=32 && c<127 ? (char)c:' ';}
static void accept_group(Broadcast *b,RDSPhase *p){
    uint16_t pi=p->block[0]>>10, group=p->block[1]>>10;
    uint16_t c=p->block[2]>>10,d=p->block[3]>>10;
    if(!pi)return;
    if(p->pi!=pi){
        p->pi=pi;p->psMask=p->rtMask=0;
        memset(p->candidate,0,sizeof p->candidate);
    }
    if((group>>12)==0){
        int k=(group&3)*2;
        p->ps[k]=safe_char(d>>8);p->ps[k+1]=safe_char(d&255);
        p->psMask|=1u<<(k/2);
        if(p->psMask==15){
            // Two complete, identical cycles in the same timing lane.
            if(!memcmp(p->ps,p->candidate,8)){
                if(b->pi!=pi)b->text[0]=0;
                b->pi=pi;memcpy(b->name,p->ps,9);
            }
            memcpy(p->candidate,p->ps,9);p->psMask=0;
        }
    }else if((group>>12)==2 && b->pi==pi){
        int type=group&0x810, n=(group&0x800)?2:4, slot=group&15;
        if(type!=p->type){p->rtMask=0;p->type=type;}
        uint8_t bytes[4]={c>>8,c&255,d>>8,d&255};
        for(int i=0;i<n;i++){
            int ch=bytes[4-n+i];
            p->rt[slot*n+i]=ch==13 ? 0:safe_char(ch);
        }
        p->rtMask|=1u<<slot;
        for(int j=0;j<16;j++){
            if(!(p->rtMask&(1u<<j)))break;
            if(memchr(p->rt+n*j,0,n) || j==15){
                p->rt[16*n]=0;
                memcpy(b->text,p->rt,sizeof b->text);break;
            }
        }
    }
}
static void rds_symbol(Broadcast *b,RDSPhase *p,float x,float y){
    uint32_t v=(x*p->prevI+y*p->prevQ)<0;
    p->prevI=x;p->prevQ=y;
    for(int i=3;i>=0;i--){
        uint32_t z=(p->block[i]<<1)|v;
        v=z>>26;p->block[i]=z&0x3ffffff;
    }
    if(syndrome(p->block[3])!=0x1b4 || syndrome(p->block[0])!=0x0fc ||
       syndrome(p->block[1])!=0x198)return;
    if(syndrome(p->block[2])!=((p->block[1]&(1u<<21))?0x350:0x168))return;
    accept_group(b,p);
}
// 16 possible bit boundaries per RDS symbol. Integrate both halves with
// opposite signs, then differentially detect in IQ to tolerate carrier phase.
static void rds_slice(Broadcast *b){
    int k=b->slot;
    float x=0,y=0;
    for(int i=0;i<16;i++){
        int j=(k-i)&15;
        float sign=i<8?1:-1;
        x+=sign*b->sliceI[j];y+=sign*b->sliceQ[j];
    }
    rds_symbol(b,&b->bits[k],x,y);
    b->slot=(k+1)&15;b->sliceI[b->slot]=b->sliceQ[b->slot]=0;
}
static inline float multiplex(Broadcast *b,float x){
    float s=sinf(b->phase),c=cosf(b->phase);
    b->pilotI+=.00065f*(x*s-b->pilotI);
    b->pilotQ+=.00065f*(x*c-b->pilotQ);
    float a=b->pilotI,d=b->pilotQ,power=a*a+d*d;
    float jitter=x-2*b->previous+b->prior;
    b->prior=b->previous;b->previous=x;
    b->roughness+=.00025f*(jitter*jitter-b->roughness);
    float noisy=fminf(1,fmaxf(0,(b->roughness-.022f)*7));
    b->quiet+=.00015f*(noisy-b->quiet);
    float target=b->mono?0:fminf(1,fmaxf(0,(power-.00075f)*340))*(1-b->quiet);
    b->blend+=.00012f*(target-b->blend);
    // Pilot phase defines the 38 kHz suppressed carrier. Recover L-R in
    // quadrature with the mono path through the same decimating FIR.
    float difference=4*x*(s*a+c*d)*(c*a-s*d)/fmaxf(power,.0001f);
    b->sliceI[b->slot]+=x*c*(4*c*c-3);
    b->sliceQ[b->slot]+=x*s*(3-4*s*s);
    b->phase+=2*M_PI*19000/240000;
    if(b->phase>=2*M_PI){b->phase-=2*M_PI;rds_slice(b);}
    return difference*b->blend;
}
static inline float clean_audio(Broadcast *b,int ch,float x){
    if(!b->reduce)return x;
    float weight=b->quiet;
    b->soft[ch]+=(.84f-.62f*weight)*(x-b->soft[ch]);
    return x+(b->soft[ch]-x)*weight;
}
