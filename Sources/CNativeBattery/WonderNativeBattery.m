#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>
#import "WonderNativeBattery.h"

// This is the same system-managed setting that System Settings uses. It is a
// private API: never call through an unrecognized selector or ABI.
static Class powerUIClass(void) {
    static Class clientClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/Versions/A/PowerUI", RTLD_NOW | RTLD_LOCAL) == NULL) return;
        Class candidate = NSClassFromString(@"PowerUISmartChargeClient");
        if (candidate == Nil) return;
        const struct { const char *name; const char *encoding; } methods[] = {
            {"initWithClientName:", "@24@0:8@16"},
            {"isMCLSupported", "B16@0:8"},
            {"availableChargeLimitsWithError:", "@24@0:8^@16"},
            {"getMCLLimitWithError:", "C24@0:8^@16"},
            {"isMCLCurrentlyEnabled:", "Q24@0:8^@16"},
            {"setMCLLimit:error:", "B28@0:8C16^@20"},
            {"disableMCL:", "B24@0:8^@16"},
        };
        for (size_t i = 0; i < sizeof(methods) / sizeof(methods[0]); i++) {
            Method method = class_getInstanceMethod(candidate, sel_registerName(methods[i].name));
            if (!method || strcmp(method_getTypeEncoding(method), methods[i].encoding) != 0) return;
        }
        clientClass = candidate;
    });
    return clientClass;
}

@protocol WBPowerUIClientInitializer
- (instancetype)initWithClientName:(NSString *)name;
@end

static id makeClient(void) {
    return [(id<WBPowerUIClientInitializer>)[powerUIClass() alloc] initWithClientName:@"WonderBox"];
}

static int readLimit(id client, WBNativeChargeLimit *limit) {
    if (!client || !((BOOL (*)(id, SEL))objc_msgSend)(client, sel_registerName("isMCLSupported"))) return 0;
    NSError *error = nil;
    NSArray *values = ((id (*)(id, SEL, NSError **))objc_msgSend)(client, sel_registerName("availableChargeLimitsWithError:"), &error);
    if (error || ![values isKindOfClass:[NSArray class]]) return -1;
    uint32_t choices = 0;
    for (id value in values) {
        if (![value isKindOfClass:[NSNumber class]]) return -1;
        int percent = [value intValue];
        if (percent < 80 || percent > 100 || [value doubleValue] != percent) return -1;
        choices |= 1u << (percent - 80);
    }
    if (!(choices & (1u << 20)) || !(choices & (choices - 1))) return -1;
    int target = ((unsigned char (*)(id, SEL, NSError **))objc_msgSend)(client, sel_registerName("getMCLLimitWithError:"), &error);
    if (error) return -1;
    unsigned long long enabled = ((unsigned long long (*)(id, SEL, NSError **))objc_msgSend)(client, sel_registerName("isMCLCurrentlyEnabled:"), &error);
    if (error) return -1;
    if (!enabled) target = 100;
    if (target < 80 || target > 100 || !(choices & (1u << (target - 80)))) return -1;
    *limit = (WBNativeChargeLimit){.choices = choices, .target = target};
    return 1;
}

int wb_native_charge_limit_read(WBNativeChargeLimit *limit) {
    @autoreleasepool {
        return readLimit(makeClient(), limit);
    }
}

bool wb_native_charge_limit_set(int target) {
    @autoreleasepool {
        if (target < 80 || target > 100) return false;
        id client = makeClient();
        WBNativeChargeLimit current;
        if (readLimit(client, &current) != 1 || !(current.choices & (1u << (target - 80)))) return false;
        if (current.target == target) return true;
        NSError *error = nil;
        BOOL ok = target == 100
            ? ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(client, sel_registerName("disableMCL:"), &error)
            : ((BOOL (*)(id, SEL, unsigned char, NSError **))objc_msgSend)(client, sel_registerName("setMCLLimit:error:"), (unsigned char)target, &error);
        return ok && !error;
    }
}
