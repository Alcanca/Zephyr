#include "MockSMC.h"
#include <math.h>
#include <string.h>
static int scenario, modes[2], writes, hiddenTargetReads;
static float targets[2], pendingTargets[2];
static int pendingTarget[2];
static unsigned short force;
static ZephyrSMCVal overrides[64];
static int overrideCount;
void mock_value(const char key[4], const char type[4], const unsigned char *bytes, int size) {
    int index=overrideCount;
    for(int i=0;i<overrideCount;i++) if(!memcmp(overrides[i].key,key,4)) { index=i; break; }
    if(index>=64 || size<0 || size>32) return;
    if(index==overrideCount) overrideCount++;
    ZephyrSMCVal *v=&overrides[index]; memset(v,0,sizeof(*v));
    memcpy(v->key,key,4); memcpy(v->dataType,type,4); memcpy(v->bytes,bytes,size);
    v->dataSize=size; v->ok=1;
}
void mock_reset(int value) {
    scenario=value; writes=0; overrideCount=0; modes[0]=modes[1]=1;
    targets[0]=targets[1]=2500; force=3;
    hiddenTargetReads=0; pendingTarget[0]=pendingTarget[1]=0;
}
int mock_mode(int fan) { return modes[fan]; }
int mock_write_count(void) { return writes; }
int zephyr_smc_open(void) { return 0; }
int zephyr_hid_temperatures(ZephyrHIDReading *out, int capacity) { (void)out; (void)capacity; return 0; }
void zephyr_smc_close(void) {}
int zephyr_smc_struct_size(void) { return 80; }
int zephyr_smc_key_at(int index, char out[5]) {
    if(index<0 || index>=overrideCount) return -1;
    memcpy(out,overrides[index].key,4); out[4]=0; return 0;
}
static int number(ZephyrSMCVal *out, float value) {
    out->dataSize=4; memcpy(out->dataType,"flt ",4); memcpy(out->bytes,&value,4); return 0;
}
int zephyr_smc_read(const char key[4], ZephyrSMCVal *out) {
    memset(out,0,sizeof(*out)); memcpy(out->key,key,4); out->ok=1;
    for(int i=0;i<overrideCount;i++) if(!memcmp(overrides[i].key,key,4)) { *out=overrides[i]; return 0; }
    if(!memcmp(key,"#KEY",4)) return number(out,(float)overrideCount);
    if(!memcmp(key,"FNum",4)) {
        if(scenario==8) return number(out,NAN);
        out->dataSize=1; memcpy(out->dataType,"ui8 ",4); out->bytes[0]=2; return 0;
    }
    if(!memcmp(key,"Ftst",4) && scenario==4) {
        out->dataSize=1; memcpy(out->dataType,"ui8 ",4); out->bytes[0]=1; return 0;
    }
    if(!memcmp(key,"FS! ",4) && scenario==9) {
        out->dataSize=2; memcpy(out->dataType,"ui16",4); out->bytes[0]=force>>8; out->bytes[1]=force&255; return 0;
    }
    if(key[0]!='F' || key[1]<'0' || key[1]>'1') return -1;
    int fan=key[1]-'0';
    if(!memcmp(key+2,"md",2)) {
        if(scenario==1 || scenario==9 || scenario==10) return -1;
        out->dataSize=1; memcpy(out->dataType,"ui8 ",4); out->bytes[0]=modes[fan]; return 0;
    }
    float value;
    if(!memcmp(key+2,"Mn",2)) value=1200;
    else if(!memcmp(key+2,"Mx",2)) value=6000;
    else if(!memcmp(key+2,"Ac",2)) { if(scenario==6) return -1; value=0; }
    else if(!memcmp(key+2,"Tg",2)) {
        if(scenario==12 && pendingTarget[fan] && hiddenTargetReads < 3) {
            hiddenTargetReads++; value=targets[fan];
        } else if(scenario==12 && pendingTarget[fan]) value=pendingTargets[fan];
        else value=targets[fan];
    }
    else return -1;
    if(scenario==9 || scenario==10) {
        unsigned short encoded=(unsigned short)value<<2;
        out->dataSize=2; memcpy(out->dataType,"fpe2",4); out->bytes[0]=encoded>>8; out->bytes[1]=encoded&255; return 0;
    }
    return number(out,value);
}
int zephyr_smc_write(const ZephyrSMCVal *v) {
    writes++;
    for(int i=0;i<overrideCount;i++) if(!memcmp(overrides[i].key,v->key,4)) {
        if(v->dataSize!=overrides[i].dataSize || v->dataSize>32) return -1;
        memcpy(overrides[i].bytes,v->bytes,v->dataSize); return 0;
    }
    if(!memcmp(v->key,"Ftst",4)) return -1;
    if(!memcmp(v->key,"FS! ",4)) { force=(v->bytes[0]<<8)|v->bytes[1]; return 0; }
    int fan=v->key[1]-'0';
    if(fan<0 || fan>1) return -1;
    if(!memcmp(v->key+2,"md",2)) {
        if(v->bytes[0]==0 && (scenario==3 || (scenario==11 && fan==0))) return -1;
        modes[fan]=v->bytes[0]; return 0;
    }
    if(!memcmp(v->key+2,"Tg",2)) {
        if(scenario==2) return -1;
        if(scenario==7) return 0;
        if(scenario==12) { memcpy(&pendingTargets[fan], v->bytes, 4); pendingTarget[fan]=1; return 0; }
        if(scenario==9 || scenario==10) targets[fan]=((v->bytes[0]<<8)|v->bytes[1])/4.f;
        else memcpy(&targets[fan],v->bytes,4);
        return 0;
    }
    return -1;
}
