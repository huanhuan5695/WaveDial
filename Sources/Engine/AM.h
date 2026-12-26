// Carrier tracking shared by AM verification and optional synchronous playback.
// Input is already channel-filtered 48 kHz complex baseband.
#pragma once
enum { AM_N=512, AM_DEC=4, AM_RATE=RX_AUDIO/AM_DEC, AM_WINDOWS=8 };
typedef struct {
    float offset, prominence, modulation, coherence;
    bool valid;
} AMWindow;
typedef struct {
    IQ data[AM_N],sum,osc,step;
    int count,dec;
    bool enabled,locked;
    float blend,low,low2,weight;
    AMWindow previous;
} AMTracker;

static inline IQ am_mul(IQ a,IQ b){
    return (IQ){a.i*b.i-a.q*b.q,a.q*b.i+a.i*b.q};
}
static inline IQ am_unit(float angle){return (IQ){cosf(angle),sinf(angle)};}
static int am_compare(const void *left,const void *right){
    float a=*(const float *)left,b=*(const float *)right;
    return (a>b)-(a<b);
}
// One FFT bin = 23.4375 Hz. Seek only near the nominal carrier, excluding
// adjacent SW broadcast channels. Quadratic interpolation uses log power.
static AMWindow am_analyse(AMTracker *a,FFTSetup setup,int width){
    float re[AM_N],im[AM_N],power[AM_N],reference[AM_N];
    for(int k=0;k<AM_N;k++){re[k]=a->data[k].i;im[k]=a->data[k].q;}
    float hann[AM_N];
    vDSP_hann_window(hann,AM_N,vDSP_HANN_DENORM);
    vDSP_vmul(re,1,hann,1,re,1,AM_N);vDSP_vmul(im,1,hann,1,im,1,AM_N);
    DSPSplitComplex z={re,im};
    vDSP_fft_zip(setup,&z,1,9,FFT_FORWARD);
    vDSP_zvmags(&z,1,power,1,AM_N);
    int peak=0;
    for(int k=-32;k<=32;k++)
        if(power[k&(AM_N-1)]>power[peak&(AM_N-1)])peak=k;
    int idx=peak&(AM_N-1);
    float max=power[idx],next=0;
    int n=0,limit=(int)(fminf(2500,width*.4f)*AM_N/AM_RATE);
    for(int k=-limit;k<=limit;k++){
        if(abs(k-peak)<=3)continue;
        float v=power[k&(AM_N-1)];
        reference[n++]=v;
        if(abs(k)<=32)next=fmaxf(next,v);
    }
    if(n<10 || max<1e-12f)return (AMWindow){0};
    qsort(reference,n,sizeof(float),am_compare);
    float left=logf(power[(idx-1)&(AM_N-1)]+1e-15f);
    float right=logf(power[(idx+1)&(AM_N-1)]+1e-15f);
    float curve=left+right-2*logf(max+1e-15f);
    float delta=curve<-.001f ? .5f*(left-right)/curve:0;
    float hz=(peak+fminf(.5f,fmaxf(-.5f,delta)))*AM_RATE/AM_N;
    float prominence=10*log10f(max/(reference[n/2]+1e-14f));
    AMWindow w={.offset=hz,.prominence=prominence};
    if(prominence<12 || max<next*1.6f || fabsf(hz)>750)return w;

    // Align to the estimated carrier. AM has correlated upper and lower
    // sidebands: more energy along the carrier axis than in quadrature.
    // An unmodulated peak has neither, random noise generally has both.
    float omega=2*M_PI*hz/AM_RATE;
    IQ rot={1,0},advance=am_unit(-omega);
    double si=0,sq=0;
    for(int k=0;k<AM_N;k++){
        IQ v=am_mul(a->data[k],rot);rot=am_mul(rot,advance);
        re[k]=v.i;im[k]=v.q;si+=v.i;sq+=v.q;
    }
    float amplitude=hypot(si,sq)/AM_N;
    if(amplitude<1e-8f)return w;
    float phase=atan2(sq,si);
    float c=cosf(phase),s=sinf(phase);
    double ea=0,eq=0,variation=0;
    for(int k=0;k<AM_N;k++){
        float x=c*re[k]+s*im[k]-amplitude;
        variation+=x*x;
        if(k<2)continue;
        // Reject DC, slow fading and residual carrier rotation.
        float di=re[k]-re[k-2],dq=im[k]-im[k-2];
        float u=c*di+s*dq,v=c*dq-s*di;
        ea+=u*u;eq+=v*v;
    }
    w.modulation=100*sqrt(variation/AM_N)/amplitude;
    w.coherence=(ea-eq)/(ea+eq+1e-18);
    w.valid=true;
    // The first decimated sample was centred 1.5 ADC-audio samples in.
    a->osc=am_unit(phase+omega*(AM_N-1.5f/AM_DEC));
    a->step=am_unit(omega/AM_DEC);
    return w;
}
static inline bool am_push(AMTracker *a,IQ z){
    a->sum.i+=z.i;a->sum.q+=z.q;
    if(++a->dec<AM_DEC)return false;
    a->dec=0;
    a->data[a->count++]=(IQ){a->sum.i/AM_DEC,a->sum.q/AM_DEC};
    a->sum=(IQ){0};
    if(a->count<AM_N)return false;
    a->count=0;return true;
}
static inline float am_audio(AMTracker *a,IQ z,FFTSetup setup,int width){
    float env=hypotf(z.i,z.q);
    if(!a->enabled)return env;
    float sync=z.i*a->osc.i+z.q*a->osc.q;
    a->osc=am_mul(a->osc,a->step);
    a->blend+=.0016f*((a->locked?1.f:0.f)-a->blend);
    float combined=env+a->blend*(sync-env);
    // Gradually soften the upper audio band on marginal carriers.
    // Prominence is per 23 Hz bin, not per audio channel. A carrier 38 dB
    // above that floor may still have very noisy 6 kHz audio.
    float target=a->locked?fminf(1,fmaxf(0,(49-a->previous.prominence)/16)):0;
    a->weight+=.0007f*(target-a->weight);
    a->low+=.29f*(combined-a->low);
    a->low2+=.29f*(a->low-a->low2);
    if(am_push(a,z)){
        AMWindow w=am_analyse(a,setup,width);
        a->locked=w.valid && a->previous.valid && fabsf(w.offset-a->previous.offset)<12;
        a->previous=w;
    }
    return combined+a->weight*(a->low2-combined);
}

static void am_summary(const AMWindow *list,int count,AMProbe *out){
    *out=(AMProbe){.windows=count};
    int best=-1,votes=0;
    for(int i=0;i<count;i++){
        if(!list[i].valid)continue;
        int matches=0;
        for(int j=0;j<count;j++)
            if(list[j].valid && fabsf(list[j].offset-list[i].offset)<22)matches++;
        if(matches>votes){best=i;votes=matches;}
    }
    if(best<0)return;
    for(int i=0;i<count;i++){
        AMWindow w=list[i];
        if(!w.valid || fabsf(w.offset-list[best].offset)>=22)continue;
        out->stable++;
        out->offset+=w.offset;out->prominence+=w.prominence;
        out->modulation+=w.modulation;out->coherence+=w.coherence;
        if(w.modulation>=1.5f && w.modulation<95 && w.coherence>.18f)out->modulated++;
    }
    out->offset/=votes;out->prominence/=votes;out->modulation/=votes;out->coherence/=votes;
}
