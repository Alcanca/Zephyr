#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
static void *fake_library(const char *, int);
static void *fake_symbol(void *, const char *);
#define dlopen fake_library
#define dlsym fake_symbol
#include "../Sources/hid.c"

static CFArrayRef source_services;
static int deny_client;
static CFTypeRef fake_client(CFAllocatorRef allocator) {
    (void)allocator;
    return deny_client ? NULL : CFRetain(CFSTR("Client"));
}
static int fake_matching(CFTypeRef client, CFDictionaryRef matching) {
    (void)client;
    int page=0,usage=0;
    assert(CFNumberGetValue(CFDictionaryGetValue(matching,CFSTR("PrimaryUsagePage")),kCFNumberIntType,&page));
    assert(CFNumberGetValue(CFDictionaryGetValue(matching,CFSTR("PrimaryUsage")),kCFNumberIntType,&usage));
    assert(page==0xff00 && usage==5);
    return 0;
}
static CFArrayRef fake_services(CFTypeRef client) { (void)client; return source_services ? CFRetain(source_services) : NULL; }
static CFTypeRef fake_property(CFTypeRef service, CFStringRef key) {
    CFTypeRef result=CFDictionaryGetValue(service,key);
    return result ? CFRetain(result) : NULL;
}
static CFTypeRef fake_event(CFTypeRef service, int64_t type, int32_t options, int64_t extra) {
    assert(type==15 && options==0 && extra==0);
    return fake_property(service,CFSTR("Temperature"));
}
static double fake_float(CFTypeRef event, int32_t field) {
    assert(field==(15<<16));
    double value=0; assert(CFNumberGetValue(event,kCFNumberDoubleType,&value)); return value;
}
static void *fake_library(const char *path, int flags) { (void)path; (void)flags; return (void *)1; }
static void *fake_symbol(void *library, const char *name) {
    (void)library;
    if(!strcmp(name,"IOHIDEventSystemClientCreate")) return (void *)fake_client;
    if(!strcmp(name,"IOHIDEventSystemClientSetMatching")) return (void *)fake_matching;
    if(!strcmp(name,"IOHIDEventSystemClientCopyServices")) return (void *)fake_services;
    if(!strcmp(name,"IOHIDServiceClientCopyProperty")) return (void *)fake_property;
    if(!strcmp(name,"IOHIDServiceClientCopyEvent")) return (void *)fake_event;
    if(!strcmp(name,"IOHIDEventGetFloatValue")) return (void *)fake_float;
    return NULL;
}
static void append(CFMutableArrayRef services, CFTypeRef product, double value) {
    CFNumberRef number=CFNumberCreate(NULL,kCFNumberDoubleType,&value);
    const void *keys[]={CFSTR("Product"),CFSTR("Temperature")};
    const void *values[]={product,number};
    CFDictionaryRef item=CFDictionaryCreate(NULL,keys,values,2,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFArrayAppendValue(services,item); CFRelease(item); CFRelease(number);
}
int main(void) {
    ZephyrHIDReading readings[10];
    assert(zephyr_hid_temperatures(NULL,10)==0 && zephyr_hid_temperatures(readings,0)==0);
    puts("PASS: invalid HID output buffers rejected");
    assert(zephyr_hid_temperatures(readings,10)==0);
    puts("PASS: missing HID services returns no fabricated sensors");
    get_float=NULL;
    assert(zephyr_hid_temperatures(readings,10)==0);
    get_float=fake_float;
    puts("PASS: absent optional HID symbol disables the source safely");
    deny_client=1; assert(zephyr_hid_temperatures(readings,10)==0); deny_client=0;
    puts("PASS: denied HID client leaves monitoring available");
    CFMutableArrayRef services=CFArrayCreateMutable(NULL,0,&kCFTypeArrayCallBacks);
    append(services,CFSTR("pACC MTR Temp Sensor"),45);
    append(services,CFSTR("pACC MTR Temp Sensor"),55);
    append(services,CFSTR("Inactive"),0);
    append(services,CFSTR("Invalid"),NAN);
    append(services,CFSTR("Invalid"),151);
    append(services,kCFBooleanTrue,125);
    source_services=services;
    assert(zephyr_hid_temperatures(readings,10)==3);
    assert(readings[0].celsius==45 && readings[1].celsius==55 && readings[2].celsius==125);
    assert(strcmp(readings[0].name,readings[1].name)!=0);
    assert(!strncmp(readings[2].name,"HID:Temperature:",16));
    puts("PASS: valid HID channels retain duplicate products and reject invalid temperatures");
    readings[1].celsius=-999;
    assert(zephyr_hid_temperatures(readings,1)==1 && readings[1].celsius==-999);
    puts("PASS: HID capacity bounds prevent buffer overflow");
    source_services=NULL; CFRelease(services);
    assert(zephyr_hid_temperatures(readings,10)==0);
    puts("PASS: disappeared HID sensors do not retain stale data");
    puts("7 HID checks passed");
    return 0;
}
