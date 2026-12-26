// Receive-only Mode S extended squitter, 2 MS/s, one sample per half-bit.
// The CRC is the transmission error check for DF17, with no bit repair.
#pragma once
uint32_t rx_adsb_crc(const uint8_t *frame){
    uint32_t rem=0;
    for(int byte=0;byte<14;byte++){
        rem^=(uint32_t)frame[byte]<<16;
        for(int j=0;j<8;j++)rem=((rem<<1)^((rem&0x800000)?0xfff409:0))&0xffffff;
    }
    return rem;
}
int rx_adsb_frames(const uint8_t *iq,int bytes,uint8_t *frames,int capacity){
    if(!iq || !frames || bytes<0 || bytes%2 || capacity<=0)return -1;
    int n=bytes/2,count=0;
    if(n<240)return 0;
    float *power=malloc((size_t)n*sizeof(float));
    if(!power)return RX_NO_BUFFER;
    for(int i=0;i<n;i++){
        float a=iq[2*i]-127.5f,b=iq[2*i+1]-127.5f;
        power[i]=a*a+b*b;
    }
    for(int i=0;i<=n-240 && count<capacity;i++){
        const float *p=power+i;
        if(p[0]<=p[1] || p[2]<=p[3] || p[7]<=p[6] || p[9]<=p[10])continue;
        float sum=p[0]+p[2]+p[7]+p[9];
        float noise=p[4]+p[5]+p[11]+p[12]+p[13]+p[14];
        if(sum<2*noise || fminf(fminf(p[0],p[2]),fminf(p[7],p[9]))<sum*.055f)continue;
        // Retry with a small neighbouring pulse correction for fractional timing.
        for(int phase=0;phase<3;phase++){
            uint8_t msg[14]={0};
            int bit=0;
            for(;bit<112;bit++){
                int k=16+2*bit;
                float d=p[k]-p[k+1];
                if(phase==1)d-=.35f*(p[k-1]-p[k]);
                if(phase==2 && k+2<240)d-=.35f*(p[k+1]-p[k+2]);
                msg[bit/8]|=(d>0)<<(7-bit%8);
                if(bit==4 && (msg[0]>>3)!=17)break;
            }
            if(bit==112 && !rx_adsb_crc(msg)){
                memcpy(frames+14*count++,msg,14);
                i+=239;
                break;
            }
        }
    }
    free(power);
    return count;
}
