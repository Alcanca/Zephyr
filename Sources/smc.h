#ifndef ZEPHYR_SMC_H
#define ZEPHYR_SMC_H

#include <stdint.h>

typedef struct {
    char key[5];
    uint32_t dataSize;
    char dataType[5];
    uint8_t bytes[32];
    int ok;
} ZephyrSMCVal;

int zephyr_smc_open(void);
void zephyr_smc_close(void);
int zephyr_smc_read(const char key[4], ZephyrSMCVal *out);
int zephyr_smc_write(const ZephyrSMCVal *value);
int zephyr_smc_key_at(int index, char out[5]);
int zephyr_smc_struct_size(void);

typedef struct {
    char name[256];
    double celsius;
} ZephyrHIDReading;

// Optional, read-only temperature source. Missing APIs/services return zero.
int zephyr_hid_temperatures(ZephyrHIDReading *out, int capacity);

#endif
