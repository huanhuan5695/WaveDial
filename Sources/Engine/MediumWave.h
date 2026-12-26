// High-resolution MW search. Process all 120 channels from one wideband
// capture. Workspaces and FFT plans belong to this call, never to playback.
#pragma once

int rx_mw_bytes(int deep){
    return deep ? 3*2*(1<<19) : 2*2*(1<<18);
}

static MWPeak mw_peak(const float *power,int n,int deltaHz){
    const double step=(double)RX_RATE/n;
    int bin=(int)lrint(deltaHz/step),peak=bin,mask=n-1;
    // Estimate both the local floor and the floor right inside the search
    // band. The latter suppresses broad, raised patches of interference.
    float sides[1024],core[384];
    int ns=0,nc=0,limit=(int)(3000/step);
    for(int k=bin-limit;k<=bin+limit;k++){
        double hz=fabs(k*step-deltaHz);
        float v=power[k&mask];
        if(hz>=1050)sides[ns++]=v;
        if(hz<=750){
            if(v>power[peak&mask])peak=k;
            core[nc++]=v;
        }
    }
    qsort(sides,ns,sizeof(float),am_compare);
    qsort(core,nc,sizeof(float),am_compare);
    float floor=fmaxf(sides[ns/2],core[nc/2]);
    float top=power[peak&mask];
    if(top<=floor || floor<=0)return (MWPeak){0};
    // Interpolate the Hann main lobe in log power to compare offsets
    // across retunings with different FFT bin boundaries.
    float l=logf(power[(peak-1)&mask]+1e-20f);
    float r=logf(power[(peak+1)&mask]+1e-20f);
    float curve=l+r-2*logf(top);
    float d=curve<-.001f ? .5f*(l-r)/curve : 0;
    float offset=(peak+fmaxf(-.5f,fminf(.5f,d)))*step-deltaHz;
    return (MWPeak){offset,10*log10f(top/floor)};
}

int rx_measure_mw(const uint8_t *raw,int length,int deep,int centerHz,int firstHz,int count,MWPeak *out){
    if(!raw || !out || length!=rx_mw_bytes(deep) || count<1 || count>120 ||
       firstHz<531000 || firstHz>1602000-(count-1)*9000 || firstHz%9000 ||
       centerHz<500000 || centerHz>2300000 || firstHz-centerHz < -1100000 ||
       firstHz+(count-1)*9000-centerHz > 1100000)return -103;
    int bits=deep ? 19:18,n=1<<bits,frames=deep ? 3:2;
    FFTSetup plan=vDSP_create_fftsetup(bits,kFFTRadix2);
    if(!plan)return RX_NO_BUFFER;
    float *work=calloc((size_t)5*n,sizeof(float));
    if(!work){vDSP_destroy_fftsetup(plan);return RX_NO_BUFFER;}
    float *re=work,*im=re+n,*hann=im+n,*mag=hann+n,*power=mag+n;
    vDSP_hann_window(hann,n,vDSP_HANN_DENORM);
    DSPSplitComplex z={re,im};
    for(int frame=0;frame<frames;frame++,raw+=2*n){
        unsigned si=0,sq=0;
        for(int j=0;j<n;j++){si+=raw[2*j];sq+=raw[2*j+1];}
        float mi=(float)si/n,mq=(float)sq/n;
        for(int j=0;j<n;j++){
            re[j]=(raw[2*j]-mi)*hann[j];
            im[j]=(raw[2*j+1]-mq)*hann[j];
        }
        vDSP_fft_zip(plan,&z,1,bits,FFT_FORWARD);
        vDSP_zvmags(&z,1,mag,1,n);
        vDSP_vadd(power,1,mag,1,power,1,n);
    }
    for(int i=0;i<count;i++)out[i]=mw_peak(power,n,firstHz+i*9000-centerHz);
    free(work);
    vDSP_destroy_fftsetup(plan);
    return 0;
}

int rx_capture_mw(rtlsdr_dev_t *dev,int deep,int centerHz,int firstHz,int count,MWPeak *out,int width,AMProbe *am){
    if(!dev || !out || (am && (count!=1 || (int64_t)centerHz-firstHz!=600000)))return -103;
    const int bytes=rx_mw_bytes(deep),chunk=131072;
    uint8_t *raw=malloc(bytes);
    if(!raw)return RX_NO_BUFFER;
    int rc=0;
    // Discard the first transfer after tuning, then accumulate contiguous IQ.
    for(int pos=-chunk;pos<bytes;pos+=chunk){
        int got=0;
        rc=rtlsdr_read_sync(dev,raw+(pos<0?0:pos),chunk,&got);
        if(rc || got!=chunk){free(raw);return rc ? rc:RX_SHORT_READ;}
    }
    rc=rx_measure_mw(raw,bytes,deep,centerHz,firstHz,count,out);
    if(!rc && am)rc=rx_measure_am(raw,(deep?26:13)*65536,width,1,am);
    free(raw);
    return rc;
}
