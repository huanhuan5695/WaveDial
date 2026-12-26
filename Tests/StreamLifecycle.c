// Linked only into stream-tests, without librtlsdr or a physical receiver.
#include "Receiver.h"
#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

struct rtlsdr_dev {
    Receiver *rx;
    int reads, stopAt, error, missing, result;
    _Atomic bool blocked, resume, inRead, returned;
};

int rtlsdr_read_sync(rtlsdr_dev_t *dev,void *buf,int len,int *n_read){
    assert(!atomic_exchange(&dev->inRead,true));
    assert(!dev->returned);
    int index=++dev->reads;
    assert(index<=dev->stopAt);
    memset(buf,index,len);
    *n_read=len;
    int rc=0;
    if(index==dev->stopAt){
        dev->blocked=true;
        while(!dev->resume)usleep(100);
        rc=dev->error;
        *n_read-=dev->missing;
    }
    dev->inRead=false;
    return rc;
}

static void *play(void *arg){
    rtlsdr_dev_t *dev=arg;
    dev->result=rx_play(dev->rx,dev);
    assert(!dev->inRead);
    dev->returned=true;
    return NULL;
}

static void session(int stopAt,int error,int missing,bool cancel){
    rtlsdr_dev_t dev={.rx=rx_create(0,180000,1,50),.stopAt=stopAt,
                      .error=error,.missing=missing};
    assert(dev.rx);
    if(!stopAt)rx_stop(dev.rx);
    pthread_t thread;
    assert(pthread_create(&thread,NULL,play,&dev)==0);
    if(stopAt){
        while(!dev.blocked)usleep(100);
        // The long sessions wrap the sample queue repeatedly. Drain audio
        // concurrently with DSP, just like the app's render callback.
        if(stopAt>16){
            float audio[512],plot[RX_PLOT];
            assert(rx_frames(dev.rx)>3072);
            rx_output(dev.rx,audio,512);
            rx_snapshot(dev.rx,plot);
        }
        if(cancel){
            rx_stop(dev.rx);
            rx_stop(dev.rx);
            assert(!dev.returned && dev.inRead);
        }
        dev.resume=true;
    }
    assert(pthread_join(thread,NULL)==0);
    assert(dev.returned && !dev.inRead && dev.reads==stopAt);
    assert(dev.result==(cancel ? 0 : error ? error : RX_SHORT_READ));
    if(stopAt<=1)assert(rx_frames(dev.rx)==0);
    rx_free(dev.rx);
}

int main(void){
    alarm(60);
    session(0,0,0,true);
    session(1,-4,65536,false);
    session(1,0,65536,false);
    session(1,0,1,false);
    session(40,-4,65536,false);
    session(40,0,64,false);
    for(int i=0;i<200;i++)session(1+i%20,i%3==0 ? -4 : 0,0,true);
    puts("PASS 200 stream cancellations, pre-stop, disconnects, short reads and queue wraparound");
}
