#include "smc.h"

#include <IOKit/IOKitLib.h>
#include <string.h>
#include <unistd.h>
#include <pthread.h>
#include <mach/mig_errors.h>

#define ZEPHYR_KERNEL_INDEX 2
#define ZEPHYR_CMD_READ_BYTES 5
#define ZEPHYR_CMD_WRITE_BYTES 6
#define ZEPHYR_CMD_READ_INDEX 8
#define ZEPHYR_CMD_READ_KEYINFO 9

typedef struct {
    char major;
    char minor;
    char build;
    char reserved[1];
    UInt16 release;
} SMCKeyDataVers;

typedef struct {
    UInt16 version;
    UInt16 length;
    UInt32 cpuPLimit;
    UInt32 gpuPLimit;
    UInt32 memPLimit;
} SMCKeyDataLimits;

typedef struct {
    UInt32 dataSize;
    UInt32 dataType;
    char dataAttributes;
} SMCKeyDataInfo;

typedef UInt8 SMCBytes[32];

typedef struct {
    UInt32 key;
    SMCKeyDataVers vers;
    SMCKeyDataLimits limits;
    SMCKeyDataInfo keyInfo;
    char result;
    char status;
    char data8;
    UInt32 data32;
    SMCBytes bytes;
} SMCKeyData;

static io_connect_t g_conn = 0;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static void close_unlocked(void);

static UInt32 fourcc(const char key[4]) {
    return ((UInt32)(unsigned char)key[0] << 24) |
           ((UInt32)(unsigned char)key[1] << 16) |
           ((UInt32)(unsigned char)key[2] << 8) |
           ((UInt32)(unsigned char)key[3]);
}

static void fourcc_string(UInt32 value, char out[5]) {
    out[0] = (char)((value >> 24) & 0xff);
    out[1] = (char)((value >> 16) & 0xff);
    out[2] = (char)((value >> 8) & 0xff);
    out[3] = (char)(value & 0xff);
    out[4] = 0;
}

static kern_return_t call_smc(SMCKeyData *input, SMCKeyData *output) {
    size_t out_size = sizeof(SMCKeyData);
    memset(output, 0, sizeof(SMCKeyData));
    kern_return_t result = IOConnectCallStructMethod(g_conn, ZEPHYR_KERNEL_INDEX, input, sizeof(SMCKeyData), output, &out_size);
    if (result == kIOReturnNotOpen || result == kIOReturnNoDevice ||
        result == MACH_SEND_INVALID_DEST || result == MIG_SERVER_DIED) {
        close_unlocked(); // Next operation reopens; never replay an uncertain write here.
    }
    if (result == kIOReturnSuccess && out_size != sizeof(SMCKeyData)) return kIOReturnBadArgument;
    return result;
}

int zephyr_smc_struct_size(void) {
    return (int)sizeof(SMCKeyData);
}

static int open_unlocked(void) {
    if (g_conn != 0) {
        return 0;
    }
    io_iterator_t iterator = 0;
    CFMutableDictionaryRef match = IOServiceMatching("AppleSMC");
    kern_return_t result = IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator);
    if (result != kIOReturnSuccess) {
        return (int)result;
    }
    io_object_t device = IOIteratorNext(iterator);
    IOObjectRelease(iterator);
    if (device == 0) {
        return (int)kIOReturnNotFound;
    }
    io_connect_t connection = 0;
    result = IOServiceOpen(device, mach_task_self_, 0, &connection);
    if (result == kIOReturnSuccess) g_conn = connection;
    IOObjectRelease(device);
    return (int)result;
}

static void close_unlocked(void) {
    if (g_conn != 0) {
        IOServiceClose(g_conn);
        g_conn = 0;
    }
}

static int read_unlocked(const char key[4], ZephyrSMCVal *out) {
    if (!key || !out) return (int)kIOReturnBadArgument;
    memset(out, 0, sizeof(*out));
    if (open_unlocked() != 0) {
        return (int)kIOReturnNotOpen;
    }
    SMCKeyData input;
    SMCKeyData output;
    memset(&input, 0, sizeof(input));
    input.key = fourcc(key);
    input.data8 = ZEPHYR_CMD_READ_KEYINFO;
    kern_return_t result = call_smc(&input, &output);
    if (result != kIOReturnSuccess) {
        return (int)result;
    }
    if (output.result != 0) { return (int)kIOReturnError; }
    out->dataSize = output.keyInfo.dataSize;
    fourcc_string(output.keyInfo.dataType, out->dataType);
    if (out->dataSize == 0 || out->dataSize > 32) {
        return (int)kIOReturnNotFound;
    }
    memset(&input, 0, sizeof(input));
    input.key = fourcc(key);
    input.data8 = ZEPHYR_CMD_READ_BYTES;
    input.keyInfo.dataSize = out->dataSize;
    result = call_smc(&input, &output);
    if (result != kIOReturnSuccess) {
        return (int)result;
    }
    if (output.result != 0) { return (int)kIOReturnError; }
    memcpy(out->key, key, 4);
    out->key[4] = 0;
    memcpy(out->bytes, output.bytes, out->dataSize);
    out->ok = 1;
    return 0;
}

static int write_unlocked(const ZephyrSMCVal *value) {
    if (!value) return (int)kIOReturnBadArgument;
    if (open_unlocked() != 0) {
        return (int)kIOReturnNotOpen;
    }
    if (value->dataSize == 0 || value->dataSize > 32) {
        return (int)kIOReturnBadArgument;
    }
    SMCKeyData input;
    SMCKeyData output;
    memset(&input, 0, sizeof(input));
    input.key = fourcc(value->key);
    input.data8 = ZEPHYR_CMD_WRITE_BYTES;
    input.keyInfo.dataSize = value->dataSize;
    memcpy(input.bytes, value->bytes, value->dataSize);
    kern_return_t result = call_smc(&input, &output);
    if (result != kIOReturnSuccess) {
        return (int)result;
    }
    if (output.result != 0) {
        return (int)kIOReturnError;
    }
    return 0;
}

static int key_at_unlocked(int index, char out[5]) {
    if (!out || index < 0) return (int)kIOReturnBadArgument;
    memset(out, 0, 5);
    if (open_unlocked() != 0) {
        return (int)kIOReturnNotOpen;
    }
    SMCKeyData input;
    SMCKeyData output;
    memset(&input, 0, sizeof(input));
    input.data8 = ZEPHYR_CMD_READ_INDEX;
    input.data32 = (UInt32)index;
    kern_return_t result = call_smc(&input, &output);
    if (result != kIOReturnSuccess) {
        return (int)result;
    }
    if (output.result != 0) { return (int)kIOReturnError; }
    fourcc_string(output.key, out);
    return 0;
}

int zephyr_smc_open(void) {
    pthread_mutex_lock(&g_lock);
    int result = open_unlocked();
    pthread_mutex_unlock(&g_lock);
    return result;
}

void zephyr_smc_close(void) {
    pthread_mutex_lock(&g_lock);
    close_unlocked();
    pthread_mutex_unlock(&g_lock);
}

int zephyr_smc_read(const char key[4], ZephyrSMCVal *out) {
    pthread_mutex_lock(&g_lock);
    int result = read_unlocked(key, out);
    pthread_mutex_unlock(&g_lock);
    return result;
}

int zephyr_smc_write(const ZephyrSMCVal *value) {
    pthread_mutex_lock(&g_lock);
    int result = write_unlocked(value);
    pthread_mutex_unlock(&g_lock);
    return result;
}

int zephyr_smc_key_at(int index, char out[5]) {
    pthread_mutex_lock(&g_lock);
    int result = key_at_unlocked(index, out);
    pthread_mutex_unlock(&g_lock);
    return result;
}
