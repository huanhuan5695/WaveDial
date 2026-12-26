#include "Receiver.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
// Generate RF from a single-channel test tone and differential biphase test
// groups. Exercise the complete path from 8-bit USB samples to decoded output.
static int bits[4096],length;
static void block(unsigned word,unsigned offset){
    unsigned value=word<<10,remainder=value;
    for(int i=25;i>=10;i--)if(remainder&(1u<<i))remainder^=0x5b9u<<(i-10);
    value|=remainder^offset;
    for(int i=25;i>=0;i--)bits[length++]=(value>>i)&1;
}
static void packets(int broken){
    length=0;
    const char *name="RADIO 25";
    for(int i=0;i<20;i++){
        int k=i%4;
        block(0x2345,0xfc);block(i<16?k:0x2000,0x198);
        block(i<16?0:0x4f4b,0x168);
        block(i<16?(name[k*2]<<8)|name[2*k+1]:0xd20,0x1b4^broken);
    }
}
static void test(int mono,int pilot,int broken){
    Receiver *r=rx_create(0,180000,1,50);
    assert(r);rx_broadcast(r,mono,1);packets(broken);
    double phase=0,l2=0,r2=0;
    int prev=-1,sign=1;uint8_t buf[65536];
    for(int i=0;i<145;i++){
        for(int j=0;j<32768;j++){
            double t=(i*32768.+j)/RX_RATE, angle=2*M_PI*19000*t,clock=t*1187.5;
            int symbol=(int)clock;
            if(symbol!=prev){if(bits[symbol%length])sign=-sign;prev=symbol;}
            double tone=7500*sin(2*M_PI*850*t);
            double rds=sign*(clock-symbol<.5?1:-1)*1800*cos(3*angle+.5);
            double fm=tone*(1+sin(2*angle))+pilot*6400*sin(angle)+rds;
            phase+=2*M_PI*(fm-600000)/RX_RATE;
            buf[2*j]=lrint(127.5+93*cos(phase));buf[2*j+1]=lrint(127.5+93*sin(phase));
        }
        rx_process(r,buf,sizeof buf);
        float l[640],rr[640];rx_stereo_output(r,l,rr,640);
        if(i>50)for(int k=0;k<640;k++){l2+=l[k]*l[k];r2+=rr[k]*rr[k];}
    }
    RXStatus s;rx_status(r,&s);
    printf("FM blend %.3f, L/R %.1f dB, PS '%s' RT '%s'\n",s.stereo,10*log10(l2/r2),s.name,s.text);
    assert(l2>1);
    if(mono || !pilot)assert(s.stereo<.01 && fabs(l2-r2)<.01*l2);
    else assert(s.stereo>.90 && l2>100*r2);
    if(broken)assert(!s.pi && !s.name[0]);
    else assert(s.pi==0x2345 && !strcmp(s.name,"RADIO 25") && !strcmp(s.text,"OK"));
    rx_free(r);
}
static void noise_test(void){
    Receiver *a=rx_create(0,180000,1,50),*b=rx_create(0,180000,1,50);
    assert(a && b);rx_broadcast(a,0,1);rx_broadcast(b,0,0);
    unsigned state=123;
    uint8_t raw[65536];float clean[640],plain[640];double c=0,p=0;
    for(int i=0;i<36;i++){
        for(unsigned k=0;k<sizeof raw;k++){
            state=state*1664525u+1013904223u;raw[k]=state>>24;
        }
        rx_process(a,raw,sizeof raw);rx_process(b,raw,sizeof raw);
        rx_output(a,clean,640);rx_output(b,plain,640);
        if(i>=15)for(int k=1;k<640;k++){
            c+=pow(clean[k]-clean[k-1],2);p+=pow(plain[k]-plain[k-1],2);
        }
    }
    RXStatus v;rx_status(a,&v);
    assert(v.reduction>.8 && v.stereo<.05 && p>0 && c<p*.65);
    printf("PASS adaptive noise suppression, high-frequency difference energy %.2f of bypass\n",c/p);
    rx_free(a);rx_free(b);
}
int main(void){
    setbuf(stdout,NULL);
    test(0,1,0);test(1,1,0);test(0,0,1);noise_test();
}
