#ifndef WONDER_NATIVE_BATTERY_H
#define WONDER_NATIVE_BATTERY_H

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint32_t choices; // Bit n corresponds to 80 + n percent.
    int target;       // Configured limit, or 100 when disabled.
} WBNativeChargeLimit;

// 1 = loaded, 0 = unsupported, -1 = system query failed.
int wb_native_charge_limit_read(WBNativeChargeLimit *limit);
bool wb_native_charge_limit_set(int target);

#endif
