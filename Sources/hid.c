#include "smc.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>

// Resolve the optional HID event APIs at runtime so an absent symbol never
// prevents launch. These calls only request Apple vendor temperature events.
typedef CFTypeRef (*CreateClient)(CFAllocatorRef);
typedef int (*SetMatching)(CFTypeRef, CFDictionaryRef);
typedef CFArrayRef (*CopyServices)(CFTypeRef);
typedef CFTypeRef (*CopyProperty)(CFTypeRef, CFStringRef);
typedef CFTypeRef (*CopyEvent)(CFTypeRef, int64_t, int32_t, int64_t);
typedef double (*GetFloat)(CFTypeRef, int32_t);

static CreateClient create_client;
static SetMatching set_matching;
static CopyServices copy_services;
static CopyProperty copy_property;
static CopyEvent copy_event;
static GetFloat get_float;
static pthread_once_t once = PTHREAD_ONCE_INIT;

static void load_api(void) {
    void *library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL);
    if (!library) return;
    create_client = (CreateClient)dlsym(library, "IOHIDEventSystemClientCreate");
    set_matching = (SetMatching)dlsym(library, "IOHIDEventSystemClientSetMatching");
    copy_services = (CopyServices)dlsym(library, "IOHIDEventSystemClientCopyServices");
    copy_property = (CopyProperty)dlsym(library, "IOHIDServiceClientCopyProperty");
    copy_event = (CopyEvent)dlsym(library, "IOHIDServiceClientCopyEvent");
    get_float = (GetFloat)dlsym(library, "IOHIDEventGetFloatValue");
    // Keep the handle for the lifetime of its function pointers.
}

int zephyr_hid_temperatures(ZephyrHIDReading *out, int capacity) {
    if (!out || capacity <= 0) return 0;
    pthread_once(&once, load_api);
    if (!create_client || !set_matching || !copy_services || !copy_property || !copy_event || !get_float) return 0;
    CFTypeRef client = create_client(kCFAllocatorDefault);
    if (!client) return 0;
    int page = 0xff00, usage = 5;
    CFNumberRef page_value = CFNumberCreate(NULL, kCFNumberIntType, &page);
    CFNumberRef usage_value = CFNumberCreate(NULL, kCFNumberIntType, &usage);
    if (!page_value || !usage_value) {
        if (page_value) CFRelease(page_value);
        if (usage_value) CFRelease(usage_value);
        CFRelease(client);
        return 0;
    }
    const void *keys[] = { CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage") };
    const void *values[] = { page_value, usage_value };
    CFDictionaryRef matching = CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (!matching) { CFRelease(page_value); CFRelease(usage_value); CFRelease(client); return 0; }
    set_matching(client, matching);
    CFRelease(matching);
    CFRelease(page_value);
    CFRelease(usage_value);
    CFArrayRef services = copy_services(client);
    int count = 0;
    if (services) {
        for (CFIndex i = 0; i < CFArrayGetCount(services) && count < capacity; i++) {
            CFTypeRef service = CFArrayGetValueAtIndex(services, i);
            // IOHIDEventTypeTemperature = 15; its level field is type << 16.
            CFTypeRef event = copy_event(service, 15, 0, 0);
            if (!event) continue;
            double value = get_float(event, 15 << 16);
            CFRelease(event);
            if (!isfinite(value) || value <= 0 || value > 150) continue;
            CFTypeRef product = copy_property(service, CFSTR("Product"));
            char name[192] = {0};
            if (product && CFGetTypeID(product) == CFStringGetTypeID()) {
                CFStringGetCString((CFStringRef)product, name, sizeof(name), kCFStringEncodingUTF8);
            }
            if (product) CFRelease(product);
            snprintf(out[count].name, sizeof(out[count].name), "HID:%s:%ld", name[0] ? name : "Temperature", (long)i);
            out[count].celsius = value;
            count++;
        }
        CFRelease(services);
    }
    CFRelease(client);
    return count;
}
