#include <IOKit/IOKitLib.h>
#include <assert.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

static kern_return_t fake_call(io_connect_t, uint32_t, const void *, size_t, void *, size_t *);
static kern_return_t fake_services(mach_port_t, CFDictionaryRef, io_iterator_t *);
static io_object_t fake_next(io_iterator_t);
static kern_return_t fake_release(io_object_t);
static kern_return_t fake_open(io_service_t, task_port_t, uint32_t, io_connect_t *);
static kern_return_t fake_close(io_connect_t);
#define IOConnectCallStructMethod fake_call
#define IOServiceGetMatchingServices fake_services
#define IOIteratorNext fake_next
#define IOObjectRelease fake_release
#define IOServiceOpen fake_open
#define IOServiceClose fake_close
#include "../Sources/smc.c"

static int opens, closes, calls, short_reply, open_failure;
static kern_return_t failure;
static kern_return_t fake_services(mach_port_t port, CFDictionaryRef match, io_iterator_t *iterator) {
    (void)port; if (match) CFRelease(match); *iterator=1; return 0;
}
static io_object_t fake_next(io_iterator_t iterator) { (void)iterator; return 2; }
static kern_return_t fake_release(io_object_t object) { (void)object; return 0; }
static kern_return_t fake_open(io_service_t service, task_port_t task, uint32_t type, io_connect_t *connection) {
    (void)service; (void)task; (void)type; opens++;
    // Deliberately leave garbage on failure; the production code must not cache it.
    *connection=123;
    return open_failure ? kIOReturnNotPermitted : 0;
}
static kern_return_t fake_close(io_connect_t connection) { assert(connection==123); closes++; return 0; }
static kern_return_t fake_call(io_connect_t connection, uint32_t selector, const void *input, size_t size, void *output, size_t *out_size) {
    assert(connection==123 && selector==2 && size==sizeof(SMCKeyData)); calls++;
    if(failure) { kern_return_t result=failure; failure=0; return result; }
    if(short_reply) { *out_size=1; return 0; }
    const SMCKeyData *in=input;
    SMCKeyData *out=output;
    if(in->data8==ZEPHYR_CMD_READ_KEYINFO) { out->keyInfo.dataSize=1; out->keyInfo.dataType=fourcc("ui8 "); }
    if(in->data8==ZEPHYR_CMD_READ_BYTES) out->bytes[0]=2;
    return 0;
}
static void *read_many(void *unused) {
    (void)unused;
    for(int i=0;i<100;i++) { ZephyrSMCVal value; assert(zephyr_smc_read("FNum",&value)==0 && value.bytes[0]==2); }
    return NULL;
}
int main(void) {
    ZephyrSMCVal value;
    assert(zephyr_smc_read(NULL,&value)!=0 && zephyr_smc_read("FNum",NULL)!=0);
    assert(zephyr_smc_write(NULL)!=0 && zephyr_smc_key_at(-1,NULL)!=0);
    puts("PASS: invalid SMC transport arguments rejected");
    open_failure=1;
    assert(zephyr_smc_open()!=0 && zephyr_smc_open()!=0 && opens==2 && g_conn==0);
    open_failure=0;
    assert(zephyr_smc_read("FNum",&value)==0 && value.ok && value.bytes[0]==2);
    assert(opens==3);
    puts("PASS: failed connection is not cached and subsequent reads recover");
    failure=MACH_SEND_INVALID_DEST;
    assert(zephyr_smc_read("FNum",&value)!=0 && !value.ok && closes==1 && g_conn==0);
    assert(zephyr_smc_read("FNum",&value)==0 && opens==4);
    puts("PASS: stale SMC connection reopens after driver disconnect");
    short_reply=1;
    assert(zephyr_smc_read("FNum",&value)!=0 && !value.ok);
    short_reply=0;
    puts("PASS: truncated driver response never becomes a valid reading");
    assert(zephyr_smc_read("FNum",&value)==0);
    int before=calls;
    failure=kIOReturnNoDevice;
    assert(zephyr_smc_write(&value)!=0 && calls==before+1 && g_conn==0);
    puts("PASS: uncertain hardware write is not replayed by the transport");
    pthread_t threads[4];
    for(int i=0;i<4;i++) assert(pthread_create(&threads[i],NULL,read_many,NULL)==0);
    for(int i=0;i<4;i++) assert(pthread_join(threads[i],NULL)==0);
    assert(opens==5);
    zephyr_smc_close();
    assert(g_conn==0);
    puts("PASS: concurrent controllers share one serialized SMC connection");
    puts("6 SMC transport checks passed");
    return 0;
}
