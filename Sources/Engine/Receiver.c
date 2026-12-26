#include "Receiver.h"
#include <Accelerate/Accelerate.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include "Broadcast.h"
#include "AirFrames.h"

enum { WFM, AM, NFM, USB_SIDE, LSB_SIDE };
enum { RING=16384, MAX_FIR=401 };
typedef struct { float i,q; } IQ;
#include "AM.h"
#include "MediumWave.h"
typedef struct {
    float h[MAX_FIR];
    IQ x[MAX_FIR*2];
    int pos,n,ratio,count;
} FIR;

struct Receiver {
    FIR first,channel;
    int mode, dir, phase;
    float prevI,prevQ,dc,prev,filtered,de,env,oscI,oscQ,cs,sn,fade,gate;
    _Atomic bool stopped;
    _Atomic float squelch;
    _Atomic uint64_t produced, consumed;
    float fifo[RING],right[RING];
    Broadcast fm;
    AMTracker am;
    RXStatus status;
    bool primed;
    int blocks;
    pthread_mutex_t lock;
    float plot[RX_PLOT],level;
    int bw;
    bool afc;
    _Atomic int correction;
    double afcSum,afcNoise;
    float afcI,afcQ,afcCos,afcSin,lastFreq,priorFreq,lastMean;
    int afcCount;
};

static float window[RX_FFT];
static FFTSetup fft;
static pthread_once_t fft_once=PTHREAD_ONCE_INIT;
static void init_fft(void){
    fft=vDSP_create_fftsetup(13,kFFTRadix2);
    vDSP_hann_window(window,RX_FFT,vDSP_HANN_DENORM);
}

// Complex baseband power, in ascending RF order. No samples are written to disk.
void rx_spectrum(const uint8_t *bytes,int blocks,float *db) {
    pthread_once(&fft_once,init_fft);
    float i[RX_FFT], q[RX_FFT], power[RX_FFT];
    DSPSplitComplex z={i,q};
    memset(db,0,RX_FFT*sizeof(float));
    for(int k=0;k<blocks;k++){
        float mi=0,mq=0;
        for(int j=0;j<RX_FFT;j++){mi+=bytes[2*j];mq+=bytes[2*j+1];}
        mi/=RX_FFT;mq/=RX_FFT;
        for(int j=0;j<RX_FFT;j++){
            i[j]=(bytes[2*j]-mi)*window[j];
            q[j]=(bytes[2*j+1]-mq)*window[j];
        }
        vDSP_fft_zip(fft,&z,1,13,FFT_FORWARD);
        vDSP_zvmags(&z,1,power,1,RX_FFT);
        vDSP_vadd(db,1,power,1,db,1,RX_FFT);
        bytes+=RX_FFT*2;
    }
    const float norm=4.0f/(blocks*128.0f*128.0f*RX_FFT*RX_FFT);
    for(int j=0;j<RX_FFT/2;j++){
        float lo=db[j],hi=db[j+RX_FFT/2];
        db[j]=10*log10f(norm*hi+1e-14f);db[j+RX_FFT/2]=10*log10f(norm*lo+1e-14f);
    }
}

int rx_scan(rtlsdr_dev_t *dev,float *db){
    // Discard old USB data and the PLL/AGC settling interval before each measurement.
    uint8_t raw[RX_FFT*2*8];
    for(int k=0;k<2;k++){
        int n=0,rc=rtlsdr_read_sync(dev,raw,sizeof raw,&n);
        if(rc<0||n!=sizeof raw)return rc<0?rc:-101;
    }
    rx_spectrum(raw,8,db);
    return 0;
}

static void fir_setup(FIR *f,int n,int ratio,float cutoff,float fs){
    f->ratio=ratio;f->n=n;
    double sum=0;
    for(int j=0;j<n;j++){
        int m=j-n/2;
        double a=2*M_PI*j/(n-1);
        double w=.42-.5*cos(a)+.08*cos(2*a);
        double v=m==0?2*cutoff/fs:sin(2*M_PI*m*cutoff/fs)/(M_PI*m);
        sum+=(f->h[j]=w*v);
    }
    for(int j=0;j<n;j++)f->h[j]/=sum;
}

// Mirrored history avoids wrap checks in the decimating filter's inner loop.
static inline bool filter(FIR *f,IQ in,IQ *out){
    int p=f->pos;
    f->x[p]=f->x[p+f->n]=in;
    if(++p==f->n)p=0;
    f->pos=p;
    if(++f->count!=f->ratio)return false;
    f->count=0;
    float a=0,b=0;
    const IQ *restrict samples=f->x+p;
    const float *restrict taps=f->h;
    for(int j=0;j<f->n;j++){
        a+=samples[j].i*taps[j];b+=samples[j].q*taps[j];
    }
    *out=(IQ){a,b};return true;
}

Receiver *rx_create(int mode,int bandwidth,int shift,int deEmphasis){
    Receiver *r=calloc(1,sizeof *r);
    if(!r)return NULL;
    if(pthread_mutex_init(&r->lock,NULL)){free(r);return NULL;}
    r->mode=mode;r->dir=shift;r->bw=bandwidth;
    r->de=1-expf(-1.f/(RX_AUDIO*deEmphasis*1e-6f));
    r->env=.1f;r->gate=1;r->level=-120; r->oscI=1;
    atomic_init(&r->stopped,false);atomic_init(&r->squelch,-120);
    atomic_init(&r->produced,0);atomic_init(&r->consumed,0);
    atomic_init(&r->correction,0);
    for(int j=0;j<RX_PLOT;j++)r->plot[j]=-120;
    float f=(mode==USB_SIDE?1:-1)*(bandwidth*.5f+200);
    r->cs=cosf(2*M_PI*f/240000.f);r->sn=sinf(2*M_PI*f/240000.f);
    fir_setup(&r->first,181,10,mode==WFM?bandwidth*.5f:65000,RX_RATE);
    fir_setup(&r->channel,mode==WFM?151:401,5,mode==WFM?15000:bandwidth*.5f,240000);
    pthread_once(&fft_once,init_fft);
    return r;
}
void rx_enable_am_sync(Receiver *r){
    if(r->mode!=AM)return;
    r->am.enabled=true;
    r->env=.015f;
}
void rx_broadcast(Receiver *r,int mono,int reduce){
    r->fm.mono=mono;r->fm.reduce=reduce;
}
void rx_status(Receiver *r,RXStatus *status){
    pthread_mutex_lock(&r->lock);*status=r->status;pthread_mutex_unlock(&r->lock);
}
void rx_free(Receiver *r){if(r){pthread_mutex_destroy(&r->lock);free(r);}}
void rx_stop(Receiver *r){atomic_store(&r->stopped,true);}
void rx_squelch(Receiver *r,float db){atomic_store(&r->squelch,db);}
uint64_t rx_frames(Receiver *r){return atomic_load(&r->produced);}
float rx_snapshot(Receiver *r,float *plot){
    pthread_mutex_lock(&r->lock);
    memcpy(plot,r->plot,sizeof r->plot);
    float db=r->level;
    pthread_mutex_unlock(&r->lock);return db;
}

static float discriminator(Receiver *r,IQ s){
    float d=atan2f(s.q*r->prevI-s.i*r->prevQ,s.i*r->prevI+s.q*r->prevQ);
    r->prevI=s.i;r->prevQ=s.q;return d;
}
static inline IQ rotate_quarter(IQ x,int phase){
    switch(phase){
        case 0:return x; case 1:return (IQ){-x.q,x.i};
        case 2:return (IQ){-x.i,-x.q}; default:return (IQ){x.q,-x.i};
    }
}

enum { MPX_RATE=RX_RATE/10, PROBE_WINDOW=MPX_RATE/40 };
static const float radToHz=MPX_RATE/(2*M_PI);

// Goertzel magnitudes at the pilot frequency and at two off-pilot reference bins.
static double line_amplitude(const float *x,double hz){
    const double coeff=2*cos(2*M_PI*hz/MPX_RATE);
    double a=0,b=0;
    for(int j=0;j<PROBE_WINDOW;j++){
        double z=x[j]+coeff*a-b;b=a;a=z;
    }
    return 2*sqrt(fmax(0,a*a+b*b-coeff*a*b))/PROBE_WINDOW;
}

static void observe_mpx(FMProbe *out,const float *x,double *low,double *high){
    double sum=0,power=0,noise=0;
    for(int j=0;j<PROBE_WINDOW;j++){
        sum+=x[j];power+=(double)x[j]*x[j];
        if(j>=2){
            double d=x[j]-2*x[j-1]+x[j-2];
            noise+=d*d;
        }
    }
    double mean=sum/PROBE_WINDOW;
    *low=fmin(*low,mean);*high=fmax(*high,mean);
    out->offset+=mean/4;
    out->deviation+=sqrt(fmax(0,power/PROBE_WINDOW-mean*mean))/4;
    out->jitter+=sqrt(noise/(PROBE_WINDOW-2))/4;
    double pilot=line_amplitude(x,19000);
    double ref=(line_amplitude(x,18600)+line_amplitude(x,19400))/2;
    double margin=20*log10((pilot+1)/(ref+1));
    out->pilot+=pilot/4;
    out->pilotMargin+=margin/4;
    if(pilot>1800 && pilot<10500 && margin>10)out->pilotBlocks++;
}

int rx_verify_fm(rtlsdr_dev_t *dev,int width,int shift,FMProbe *out){
    enum { bytes=524288 };
    uint8_t *raw=malloc(bytes);
    if(!raw)return -102;
    int rc=0;
    for(int k=0;k<2;k++){
        int n=0,len=k==0?131072:bytes;
        rc=rtlsdr_read_sync(dev,raw,len,&n);
        if(rc<0 || n!=len){free(raw);return rc<0?rc:-101;}
    }
    rc=rx_measure_fm(raw,bytes,width,shift,out);
    free(raw);
    return rc;
}

int rx_measure_fm(const uint8_t *raw,int bytes,int width,int shift,FMProbe *out){
    if(!raw || !out || bytes<490000 || (shift!=1 && shift!=-1))return -103;
    Receiver *r=rx_create(WFM,width,shift,50);
    if(!r)return -102;
    memset(out,0,sizeof *out);
    float block[PROBE_WINDOW];
    int skip=500,count=0,windows=0;
    double low=INFINITY,high=-INFINITY;
    for(int k=0;k<bytes && windows<4;k+=2){
        IQ x={(raw[k]-127.5f)/128.f,(raw[k+1]-127.5f)/128.f},y;
        x=rotate_quarter(x,r->phase);
        r->phase=(r->phase+4+shift)&3;
        if(!filter(&r->first,x,&y))continue;
        float deviation=discriminator(r,y)*radToHz;
        if(skip>0){skip--;continue;}
        block[count++]=deviation;
        if(count==PROBE_WINDOW){
            observe_mpx(out,block,&low,&high);windows++;count=0;
        }
    }
    out->scatter=high-low;
    rx_free(r);
    return windows==4?0:-103;
}

// Discard the channel filter transient, then verify four or eight independent
// windows. A verification pass never sends samples to the audio FIFO.
int rx_measure_am(const uint8_t *raw,int length,int width,int shift,AMProbe *out){
    if(!raw || !out || length<0 || length%2 || width<4000 || width>12000 ||
       (shift!=1 && shift!=-1))return -103;
    Receiver *r=rx_create(AM,width,shift,50);
    if(!r)return RX_NO_BUFFER;
    AMWindow windows[AM_WINDOWS];
    int skip=160,n=0;
    for(int k=0;k<length && n<AM_WINDOWS;k+=2){
        IQ x={(raw[k]-127.5f)/128.f,(raw[k+1]-127.5f)/128.f},y,z;
        x=rotate_quarter(x,r->phase);
        r->phase=(r->phase+4+shift)&3;
        if(!filter(&r->first,x,&y) || !filter(&r->channel,y,&z))continue;
        if(skip>0){skip--;continue;}
        if(am_push(&r->am,z))windows[n++]=am_analyse(&r->am,fft,width);
    }
    am_summary(windows,n,out);
    rx_free(r);
    return n>=4?0:-103;
}

int rx_verify_am(rtlsdr_dev_t *dev,int width,int shift,int deep,AMProbe *out){
    const int length=(deep?26:13)*65536;
    uint8_t *raw=malloc(length);
    if(!raw)return RX_NO_BUFFER;
    int rc=0;
    for(int k=0;k<2;k++){
        int n=0,bytes=k==0?131072:length;
        rc=rtlsdr_read_sync(dev,raw,bytes,&n);
        if(rc || n!=bytes){free(raw);return rc?rc:RX_SHORT_READ;}
    }
    rc=rx_measure_am(raw,length,width,shift,out);
    free(raw);
    return rc;
}

static void set_correction(Receiver *r,int hz){
    hz=hz>8000?8000:(hz< -8000?-8000:hz);
    atomic_store(&r->correction,hz);
    float angle=-2*M_PI*hz/RX_RATE;
    r->afcCos=cosf(angle);r->afcSin=sinf(angle);
}
void rx_enable_afc(Receiver *r,int initialHz){
    if(r->mode!=WFM)return;
    r->afc=true;r->afcI=1;r->afcQ=0;r->lastMean=INFINITY;
    set_correction(r,initialHz);
}
int rx_correction(Receiver *r){return atomic_load(&r->correction);}

// Estimate residual bias over consecutive 250 ms windows. Reject noisy, ambiguous
// or widely off-channel measurements rather than tracking an adjacent service.
static void follow_carrier(Receiver *r,float hz){
    float d=hz-2*r->lastFreq+r->priorFreq;
    r->priorFreq=r->lastFreq;r->lastFreq=hz;
    r->afcSum+=hz;r->afcNoise+=d*d;
    if(++r->afcCount<MPX_RATE/4)return;
    float mean=r->afcSum/r->afcCount;
    float jitter=sqrt(r->afcNoise/r->afcCount);
    if(jitter<30000 && fabsf(mean)<12000 && fabsf(mean-r->lastMean)<1800 && fabsf(mean)>160){
        int delta=(int)lrintf(fmaxf(-800,fminf(800,mean*0.35f)));
        set_correction(r,rx_correction(r)+delta);
    }
    r->lastMean=jitter<30000?mean:INFINITY;
    r->afcSum=0;r->afcNoise=0;r->afcCount=0;
}
static void update_plot(Receiver *r,const uint8_t *raw){
    float p[RX_FFT],line[RX_PLOT];
    rx_spectrum(raw,2,p);
    int center=RX_FFT/2-r->dir*RX_FFT/4+(int)lrintf(rx_correction(r)*(float)RX_FFT/RX_RATE);
    int half=(int)(.5*r->bw*RX_FFT/RX_RATE);
    float rms=0;
    for(int j=center-half;j<=center+half;j++)rms+=powf(10.f,p[j]*.1f);
    float db=10*log10f(rms/1.5f+1e-12f);
    for(int j=0;j<RX_PLOT;j++)
        vDSP_maxv(p+j*(RX_FFT/RX_PLOT),1,line+j,RX_FFT/RX_PLOT);
    float noise=0;
    int count=0;
    for(int j=0;j<RX_FFT;j+=8)if(abs(j-center)>half+50){noise+=p[j];count++;}
    if(!pthread_mutex_trylock(&r->lock)){
        r->status.noise=noise/fmaxf(1,count);
        r->level=db;
        memcpy(r->plot,line,sizeof line);
        pthread_mutex_unlock(&r->lock);
    }
}

void rx_process(Receiver *r,const uint8_t *raw,unsigned bytes){
    if(bytes>=4*RX_FFT && (r->blocks++%5)==0)update_plot(r,raw);
    uint64_t head=atomic_load_explicit(&r->produced,memory_order_relaxed);
    uint64_t tail=atomic_load_explicit(&r->consumed,memory_order_acquire);
    float l2=0,r2=0;unsigned samples=0;
    Broadcast *b=&r->fm;
    float gate=r->level>=atomic_load(&r->squelch)?1.f:0.f;
    for(unsigned k=0;k+1<bytes;k+=2){
        float a=(raw[k]-127.5f)/128.f,quadrature=(raw[k+1]-127.5f)/128.f;
        // Offset the tuner by +/- Fs/4 so that USB DC never sits on the station.
        IQ x=rotate_quarter((IQ){a,quadrature},r->phase);
        if(r->afc){
            x=(IQ){x.i*r->afcI-x.q*r->afcQ,x.q*r->afcI+x.i*r->afcQ};
            float t=r->afcI*r->afcCos-r->afcQ*r->afcSin;
            r->afcQ=r->afcQ*r->afcCos+r->afcI*r->afcSin;r->afcI=t;
            if((k&4095)==4094){
                float len=hypotf(r->afcI,r->afcQ);
                r->afcI/=len;r->afcQ/=len;
            }
        }
        r->phase=(r->phase+4+r->dir)&3;
        IQ y;
        if(!filter(&r->first,x,&y))continue;
        if(r->mode==WFM){
            y=(IQ){discriminator(r,y),0};
            y.q=multiplex(b,y.i);
            if(r->afc)follow_carrier(r,y.i*radToHz);
        }
        else if(r->mode>=USB_SIDE){
            y=(IQ){y.i*r->oscI+y.q*r->oscQ,y.q*r->oscI-y.i*r->oscQ};
            float t=r->oscI*r->cs-r->oscQ*r->sn;
            r->oscQ=r->oscQ*r->cs+r->oscI*r->sn;r->oscI=t;
        }
        IQ z;
        if(!filter(&r->channel,y,&z))continue;
        float s,diff=0;
        if(r->mode==WFM){
            b->filteredDiff+=r->de*(z.q-b->filteredDiff);
            b->dcDiff=.993f*b->dcDiff+b->filteredDiff-b->prevDiff;
            b->prevDiff=b->filteredDiff;diff=b->dcDiff;
            r->filtered+=r->de*(z.i-r->filtered);s=r->filtered;
        }else if(r->mode==AM)s=am_audio(&r->am,z,fft,r->bw);
        else if(r->mode==NFM)s=discriminator(r,z);
        else s=z.i*r->oscI-z.q*r->oscQ;
        r->dc=.993f*r->dc+s-r->prev;r->prev=s;
        float peak=fabsf(r->dc)+fabsf(diff);
        r->env+=(peak-r->env)*(peak>r->env?.005f:.00002f);
        float floor=r->mode==WFM?.18f:r->mode==NFM?.08f:.0008f;
        float gain=.32f/fmaxf(r->env,floor);
        r->fade=fminf(1,r->fade+1.f/720);
        r->gate+=(gate-r->gate)*.003f;
        float left=clean_audio(b,0,(r->dc+diff)*gain);
        float right=clean_audio(b,1,(r->dc-diff)*gain);
        left=fmaxf(-.96f,fminf(.96f,left))*r->fade*r->gate;
        right=fmaxf(-.96f,fminf(.96f,right))*r->fade*r->gate;
        l2+=left*left;r2+=right*right;samples++;
        if(head-tail<RING){
            r->fifo[head&(RING-1)]=left;r->right[head&(RING-1)]=right;head++;
        }
    }
    if(r->mode>=USB_SIDE){
        float len=hypotf(r->oscI,r->oscQ);
        r->oscI/=len;r->oscQ/=len;
    }
    if(samples && !pthread_mutex_trylock(&r->lock)){
        RXStatus *v=&r->status;
        v->amLocked=r->am.locked;v->amOffset=r->am.locked?r->am.previous.offset:0;
        v->left=sqrtf(l2/samples);v->right=sqrtf(r2/samples);
        v->stereo=b->blend;v->reduction=b->reduce?b->quiet:0;v->pi=b->pi;
        memcpy(v->name,b->name,sizeof v->name);memcpy(v->text,b->text,sizeof v->text);
        pthread_mutex_unlock(&r->lock);
    }
    atomic_store_explicit(&r->produced,head,memory_order_release);
}

// No locks, file access or memory allocation in the speaker callback.
void rx_output(Receiver *r,float *dst,unsigned frames){
    rx_stereo_output(r,dst,NULL,frames);
}
void rx_stereo_output(Receiver *r,float *dst,float *right,unsigned frames){
    uint64_t tail=atomic_load_explicit(&r->consumed,memory_order_relaxed);
    uint64_t avail=atomic_load_explicit(&r->produced,memory_order_acquire)-tail;
    if(!r->primed && avail>=3072)r->primed=true;
    unsigned n=r->primed?(avail<frames?(unsigned)avail:frames):0;
    for(unsigned k=0;k<n;k++)dst[k]=r->fifo[(tail+k)&(RING-1)];
    if(right){
        for(unsigned k=0;k<n;k++)right[k]=r->right[(tail+k)&(RING-1)];
        if(n<frames)memset(right+n,0,(frames-n)*sizeof(float));
    }
    if(n<frames){memset(dst+n,0,(frames-n)*sizeof(float));r->primed=false;}
    atomic_store_explicit(&r->consumed,tail+n,memory_order_release);
}
// Keep libusb transfers on the owning radio.usb queue. A synchronous read has
// completed when it returns, so closing the dongle never needs to race a bulk
// transfer cancellation callback. The DSP thread never sees a USB handle.
enum { USB_BYTES=65536, USB_SLOTS=8 };
typedef struct {
    Receiver *receiver;
    pthread_mutex_t mutex;
    pthread_cond_t changed;
    bool done;
    unsigned readIndex,writeIndex,queued;
    uint8_t data[USB_SLOTS][USB_BYTES];
} Stream;

static void *consume(void *arg){
    Stream *s=arg;
    pthread_mutex_lock(&s->mutex);
    for(;;){
        while(!s->queued && !s->done)
            pthread_cond_wait(&s->changed,&s->mutex);
        if(s->done)break;
        const uint8_t *block=s->data[s->readIndex];
        // Keep this slot counted as queued until DSP has consumed all of it.
        pthread_mutex_unlock(&s->mutex);
        rx_process(s->receiver,block,USB_BYTES);
        pthread_mutex_lock(&s->mutex);
        s->readIndex=(s->readIndex+1)%USB_SLOTS;
        s->queued--;
        pthread_cond_signal(&s->changed);
    }
    pthread_mutex_unlock(&s->mutex);
    return NULL;
}

int rx_play(Receiver *r,rtlsdr_dev_t *dev){
    if(atomic_load(&r->stopped))return 0;
    Stream *s=calloc(1,sizeof *s);
    if(!s)return RX_NO_BUFFER;
    s->receiver=r;
    pthread_t worker;
    int rc=RX_WORKER_ERROR;
    if(pthread_mutex_init(&s->mutex,NULL))goto release;
    if(pthread_cond_init(&s->changed,NULL))goto destroyMutex;
    if(pthread_create(&worker,NULL,consume,s))goto destroyCondition;
    rc=0;
    pthread_mutex_lock(&s->mutex);
    while(!atomic_load(&r->stopped)){
        while(s->queued==USB_SLOTS && !atomic_load(&r->stopped))
            pthread_cond_wait(&s->changed,&s->mutex);
        if(atomic_load(&r->stopped))break;
        uint8_t *block=s->data[s->writeIndex];
        pthread_mutex_unlock(&s->mutex);
        int n=0;
        rc=rtlsdr_read_sync(dev,block,USB_BYTES,&n);
        pthread_mutex_lock(&s->mutex);
        if(atomic_load(&r->stopped)){rc=0;break;}
        if(rc!=0 || n!=USB_BYTES){if(!rc)rc=RX_SHORT_READ;break;}
        s->writeIndex=(s->writeIndex+1)%USB_SLOTS;
        s->queued++;
        pthread_cond_signal(&s->changed);
    }
    s->done=true;
    pthread_cond_signal(&s->changed);
    pthread_mutex_unlock(&s->mutex);
    pthread_join(worker,NULL);
destroyCondition:
    pthread_cond_destroy(&s->changed);
destroyMutex:
    pthread_mutex_destroy(&s->mutex);
release:
    free(s);
    return rc;
}
