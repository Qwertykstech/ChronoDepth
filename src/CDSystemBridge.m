#import "CDSystemBridge.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <spawn.h>
#import <unistd.h>
#import <string.h>

#if __has_include(<rootless.h>)
#import <rootless.h>
#else
#define ROOT_PATH(path) path
#define ROOT_PATH_NS(path) path
#endif

extern char **environ;

@implementation CDBluetoothDeviceInfo
@end

@implementation CDNowPlayingInfo
@end

typedef struct {
    BOOL active;
    BOOL enabled;
    BOOL sunSchedulePermitted;
    int mode;
    struct {
        struct { int hour; int minute; } fromTime;
        struct { int hour; int minute; } toTime;
    } schedule;
    unsigned long long disableFlags;
    BOOL available;
} CDBlueLightStatusData;

typedef void (*CDBKSDisplayBrightnessSetFunc)(float level, int unknown);
typedef void (*CDMRGetNowPlayingInfoFunc)(dispatch_queue_t queue, void (^completion)(CFDictionaryRef info));
typedef void (*CDMRGetNowPlayingIsPlayingFunc)(dispatch_queue_t queue, void (^completion)(Boolean isPlaying));
typedef Boolean (*CDMRSendCommandFunc)(unsigned int command, CFDictionaryRef options);
typedef BOOL (*CDCTCellularGetFunc)(void);
typedef void (*CDCTCellularSetFunc)(BOOL enabled);

static id CDSharedOf(NSString *className, NSString *selName) {
    Class cls = NSClassFromString(className);
    SEL sel = NSSelectorFromString(selName);
    if (!cls || ![cls respondsToSelector:sel]) return nil;
    @try {
        typedef id (*GetIMP)(id, SEL);
        return ((GetIMP)objc_msgSend)(cls, sel);
    } @catch (NSException *ex) { return nil; }
}

@implementation CDSystemBridge

#pragma mark - Brightness

+ (void)setSystemBrightness:(CGFloat)level {
    float clamped = (float)MAX(0.01, MIN(1.0, level));
    [UIScreen mainScreen].brightness = clamped;

    static CDBKSDisplayBrightnessSetFunc bksSet = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY);
        if (handle) bksSet = (CDBKSDisplayBrightnessSetFunc)dlsym(handle, "BKSDisplayBrightnessSet");
    });
    if (bksSet) bksSet(clamped, 1);
}

#pragma mark - Wi-Fi

+ (BOOL)isWiFiEnabled:(NSString **)outSSID {
    id mgr = CDSharedOf(@"SBWiFiManager", @"sharedInstance");
    if (!mgr) return NO;
    @try {
        SEL enSel = NSSelectorFromString(@"wiFiEnabled");
        BOOL enabled = NO;
        if ([mgr respondsToSelector:enSel]) {
            typedef BOOL (*BoolIMP)(id, SEL);
            enabled = ((BoolIMP)objc_msgSend)(mgr, enSel);
        }
        if (outSSID && enabled) {
            SEL netSel = NSSelectorFromString(@"currentNetworkName");
            if ([mgr respondsToSelector:netSel]) {
                typedef NSString *(*StrIMP)(id, SEL);
                *outSSID = ((StrIMP)objc_msgSend)(mgr, netSel);
            }
        }
        return enabled;
    } @catch (NSException *ex) { return NO; }
}

+ (void)setWiFiEnabled:(BOOL)enabled {
    id mgr = CDSharedOf(@"SBWiFiManager", @"sharedInstance");
    if (!mgr) return;
    @try {
        SEL setSel = NSSelectorFromString(@"setWiFiEnabled:");
        if ([mgr respondsToSelector:setSel]) {
            typedef void (*SetBoolIMP)(id, SEL, BOOL);
            ((SetBoolIMP)objc_msgSend)(mgr, setSel, enabled);
        }
    } @catch (NSException *ex) {}
}

+ (NSArray<NSString *> *)knownWiFiNetworkNames {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSString *current = nil;
    [self isWiFiEnabled:&current];

    NSArray<NSString *> *paths = @[
        @"/Library/Preferences/com.apple.wifi.known-networks.plist",
        @"/Library/Preferences/SystemConfiguration/com.apple.wifi.plist"
    ];
    for (NSString *path in paths) {
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
        if (!dict) continue;
        for (id key in dict) {
            id entry = dict[key];
            if ([entry isKindOfClass:[NSDictionary class]]) {
                NSString *ssid = entry[@"SSID_STR"] ?: entry[@"SSID"];
                if ([ssid isKindOfClass:[NSString class]] && ssid.length > 0 &&
                    ![ssid isEqualToString:current] && ![names containsObject:ssid]) {
                    [names addObject:ssid];
                }
            } else if ([entry isKindOfClass:[NSArray class]]) {
                for (id sub in (NSArray *)entry) {
                    if ([sub isKindOfClass:[NSDictionary class]]) {
                        NSString *ssid = sub[@"SSID_STR"];
                        if ([ssid isKindOfClass:[NSString class]] && ssid.length > 0 &&
                            ![ssid isEqualToString:current] && ![names containsObject:ssid]) {
                            [names addObject:ssid];
                        }
                    }
                }
            }
            if (names.count >= 4) break;
        }
        if (names.count > 0) break;
    }
    return names;
}

#pragma mark - Cellular & Carrier

+ (NSString *)carrierDisplayName {
    id tm = CDSharedOf(@"SBTelephonyManager", @"sharedTelephonyManager");
    if (tm) {
        @try {
            SEL sel = NSSelectorFromString(@"operatorName");
            if ([tm respondsToSelector:sel]) {
                typedef NSString *(*StrIMP)(id, SEL);
                NSString *op = ((StrIMP)objc_msgSend)(tm, sel);
                if (op.length > 0) return op;
            }
        } @catch (NSException *ex) {}
    }
    return @"Мобильная сеть";
}

+ (BOOL)isCellularDataEnabled {
    static CDCTCellularGetFunc getFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *h = dlopen("/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony", RTLD_LAZY);
        if (h) getFn = (CDCTCellularGetFunc)dlsym(h, "CTCellularDataPlanGetIsEnabled");
    });
    if (getFn) return getFn();

    id tm = CDSharedOf(@"SBTelephonyManager", @"sharedTelephonyManager");
    if (tm) {
        @try {
            SEL sel = NSSelectorFromString(@"isUsingDataConnection");
            if ([tm respondsToSelector:sel]) {
                typedef BOOL (*BoolIMP)(id, SEL);
                return ((BoolIMP)objc_msgSend)(tm, sel);
            }
        } @catch (NSException *ex) {}
    }
    return YES;
}

+ (void)setCellularDataEnabled:(BOOL)enabled {
    static CDCTCellularSetFunc setFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *h = dlopen("/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony", RTLD_LAZY);
        if (h) setFn = (CDCTCellularSetFunc)dlsym(h, "CTCellularDataPlanSetIsEnabled");
    });
    if (setFn) {
        setFn(enabled);
    }

    // Secondary path for iOS 16-17 CoreTelephonyClient if available
    Class ctClientCls = NSClassFromString(@"CoreTelephonyClient");
    if (ctClientCls) {
        @try {
            static id gCTClient = nil;
            static dispatch_once_t ctOnce;
            dispatch_once(&ctOnce, ^{
                gCTClient = [[ctClientCls alloc] init];
            });
            SEL setSel = NSSelectorFromString(@"setCellularDataEnabled:completion:");
            if (gCTClient && [gCTClient respondsToSelector:setSel]) {
                typedef void (*CTSetIMP)(id, SEL, BOOL, void (^)(NSError *));
                ((CTSetIMP)objc_msgSend)(gCTClient, setSel, enabled, ^(NSError *err) {});
            }
        } @catch (NSException *ex) {}
    }
}

#pragma mark - Bluetooth (Cached Manager + Real Device Connect/Disconnect!)

+ (id)_btManager {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_LAZY);
    });
    return CDSharedOf(@"BluetoothManager", @"sharedInstance");
}

+ (BOOL)isBluetoothEnabled {
    id mgr = [self _btManager];
    if (!mgr) return NO;
    @try {
        SEL sel = NSSelectorFromString(@"powered");
        if (![mgr respondsToSelector:sel]) sel = NSSelectorFromString(@"enabled");
        if ([mgr respondsToSelector:sel]) {
            typedef BOOL (*BoolIMP)(id, SEL);
            return ((BoolIMP)objc_msgSend)(mgr, sel);
        }
    } @catch (NSException *ex) {}
    return NO;
}

+ (void)setBluetoothEnabled:(BOOL)enabled {
    id mgr = [self _btManager];
    if (!mgr) return;
    @try {
        typedef void (*SetBoolIMP)(id, SEL, BOOL);
        SEL pSel = NSSelectorFromString(@"setPowered:");
        if ([mgr respondsToSelector:pSel]) ((SetBoolIMP)objc_msgSend)(mgr, pSel, enabled);
        SEL eSel = NSSelectorFromString(@"setEnabled:");
        if ([mgr respondsToSelector:eSel]) ((SetBoolIMP)objc_msgSend)(mgr, eSel, enabled);
    } @catch (NSException *ex) {}
}

+ (NSArray<CDBluetoothDeviceInfo *> *)pairedBluetoothDevices {
    NSMutableArray<CDBluetoothDeviceInfo *> *list = [NSMutableArray array];
    id mgr = [self _btManager];
    if (!mgr) return list;
    @try {
        SEL pSel = NSSelectorFromString(@"pairedDevices");
        if (![mgr respondsToSelector:pSel]) return list;
        typedef NSArray *(*ArrIMP)(id, SEL);
        NSArray *raw = ((ArrIMP)objc_msgSend)(mgr, pSel);
        for (id dev in raw) {
            CDBluetoothDeviceInfo *info = [[CDBluetoothDeviceInfo alloc] init];
            info.rawDevice = dev;
            SEL nameSel = NSSelectorFromString(@"name");
            if ([dev respondsToSelector:nameSel]) {
                typedef NSString *(*StrIMP)(id, SEL);
                info.name = ((StrIMP)objc_msgSend)(dev, nameSel) ?: @"Устройство";
            } else {
                info.name = @"Устройство";
            }
            SEL addrSel = NSSelectorFromString(@"address");
            if ([dev respondsToSelector:addrSel]) {
                typedef NSString *(*StrIMP)(id, SEL);
                info.address = ((StrIMP)objc_msgSend)(dev, addrSel) ?: @"";
            }
            SEL connSel = NSSelectorFromString(@"connected");
            if ([dev respondsToSelector:connSel]) {
                typedef BOOL (*BoolIMP)(id, SEL);
                info.connected = ((BoolIMP)objc_msgSend)(dev, connSel);
            }
            [list addObject:info];
        }
        [list sortUsingComparator:^NSComparisonResult(CDBluetoothDeviceInfo *a, CDBluetoothDeviceInfo *b) {
            if (a.connected != b.connected) return a.connected ? NSOrderedAscending : NSOrderedDescending;
            return [a.name localizedCaseInsensitiveCompare:b.name];
        }];
    } @catch (NSException *ex) {}
    return list;
}

+ (NSString *)connectedBluetoothDeviceName {
    id mgr = [self _btManager];
    if (!mgr) return nil;
    @try {
        SEL cSel = NSSelectorFromString(@"connectedDevices");
        if ([mgr respondsToSelector:cSel]) {
            typedef NSArray *(*ArrIMP)(id, SEL);
            NSArray *conns = ((ArrIMP)objc_msgSend)(mgr, cSel);
            id first = conns.firstObject;
            SEL nSel = NSSelectorFromString(@"name");
            if (first && [first respondsToSelector:nSel]) {
                typedef NSString *(*StrIMP)(id, SEL);
                NSString *name = ((StrIMP)objc_msgSend)(first, nSel);
                if (name.length > 0) return name;
            }
        }
    } @catch (NSException *ex) {}
    return nil;
}

+ (void)toggleBluetoothDeviceConnection:(CDBluetoothDeviceInfo *)device {
    if (!device.rawDevice) return;
    id mgr = [self _btManager];
    @try {
        if (device.connected) {
            SEL mgrDis = NSSelectorFromString(@"disconnectDevice:");
            if (mgr && [mgr respondsToSelector:mgrDis]) {
                typedef void (*DevIMP)(id, SEL, id);
                ((DevIMP)objc_msgSend)(mgr, mgrDis, device.rawDevice);
            }
            SEL devDis = NSSelectorFromString(@"disconnect");
            if ([device.rawDevice respondsToSelector:devDis]) {
                typedef void (*VoidIMP)(id, SEL);
                ((VoidIMP)objc_msgSend)(device.rawDevice, devDis);
            }
        } else {
            SEL mgrConn = NSSelectorFromString(@"connectDevice:");
            if (mgr && [mgr respondsToSelector:mgrConn]) {
                typedef void (*DevIMP)(id, SEL, id);
                ((DevIMP)objc_msgSend)(mgr, mgrConn, device.rawDevice);
            }
            SEL devConn = NSSelectorFromString(@"connect");
            if ([device.rawDevice respondsToSelector:devConn]) {
                typedef void (*VoidIMP)(id, SEL);
                ((VoidIMP)objc_msgSend)(device.rawDevice, devConn);
            }
        }
    } @catch (NSException *ex) {}
}

#pragma mark - Flashlight

+ (NSUInteger)flashlightLevel {
    id fc = CDSharedOf(@"SBUIFlashlightController", @"sharedInstance");
    if (fc) {
        @try {
            SEL sel = NSSelectorFromString(@"level");
            if ([fc respondsToSelector:sel]) {
                typedef NSUInteger (*UIntIMP)(id, SEL);
                return ((UIntIMP)objc_msgSend)(fc, sel);
            }
        } @catch (NSException *ex) {}
    }
    AVCaptureDevice *dev = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    return (dev.hasTorch && dev.torchMode == AVCaptureTorchModeOn) ? 3 : 0;
}

+ (void)setFlashlightLevel:(NSUInteger)level {
    NSUInteger clamped = MIN((NSUInteger)4, level);
    id fc = CDSharedOf(@"SBUIFlashlightController", @"sharedInstance");
    if (fc) {
        @try {
            if (clamped == 0) {
                SEL offSel = NSSelectorFromString(@"turnFlashlightOffForReason:");
                if ([fc respondsToSelector:offSel]) {
                    typedef void (*OffIMP)(id, SEL, NSString *);
                    ((OffIMP)objc_msgSend)(fc, offSel, @"ChronoDepth");
                    return;
                }
            }
            SEL sel = NSSelectorFromString(@"setLevel:");
            if ([fc respondsToSelector:sel]) {
                typedef void (*SetUIntIMP)(id, SEL, NSUInteger);
                ((SetUIntIMP)objc_msgSend)(fc, sel, clamped);
                return;
            }
        } @catch (NSException *ex) {}
    }
    AVCaptureDevice *dev = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    if (dev.hasTorch) {
        NSError *err = nil;
        if ([dev lockForConfiguration:&err]) {
            if (clamped == 0) {
                dev.torchMode = AVCaptureTorchModeOff;
            } else {
                [dev setTorchModeOnWithLevel:((float)clamped / 4.0f) error:&err];
            }
            [dev unlockForConfiguration];
        }
    }
}

+ (void)setFlashlightFloatLevel:(CGFloat)normalizedLevel {
    CGFloat clamped = MAX(0.0, MIN(1.0, normalizedLevel));
    if (clamped < 0.03) {
        [self setFlashlightLevel:0];
        return;
    }
    // Sync SpringBoard's discrete level (1..4) AND fine-tune continuous AVCaptureDevice level
    NSUInteger discrete = (NSUInteger)MAX(1, MIN(4, (NSInteger)llround(clamped * 4.0)));
    [self setFlashlightLevel:discrete];

    AVCaptureDevice *dev = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    if (dev.hasTorch) {
        NSError *err = nil;
        if ([dev lockForConfiguration:&err]) {
            [dev setTorchModeOnWithLevel:(float)MAX(0.05, MIN(1.0, clamped)) error:&err];
            [dev unlockForConfiguration];
        }
    }
}

#pragma mark - Cached System Mode Singletons (Fixes XPC Cancellation + Optimizes RAM!)

+ (id)_styleModeObj {
    static id gStyleMode = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/UIKitServices.framework/UIKitServices", RTLD_LAZY);
        Class cls = NSClassFromString(@"UISUserInterfaceStyleMode");
        if (cls) {
            @try {
                SEL initSel = NSSelectorFromString(@"initWithDelegate:");
                id obj = [cls alloc];
                if ([obj respondsToSelector:initSel]) {
                    typedef id (*InitIMP)(id, SEL, id);
                    gStyleMode = ((InitIMP)objc_msgSend)(obj, initSel, nil);
                } else {
                    gStyleMode = [obj init];
                }
            } @catch (NSException *ex) {}
        }
    });
    return gStyleMode;
}

+ (BOOL)isDarkModeEnabled {
    id obj = [self _styleModeObj];
    if (!obj) return (UITraitCollection.currentTraitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    @try {
        SEL sel = NSSelectorFromString(@"modeValue");
        if ([obj respondsToSelector:sel]) {
            typedef NSInteger (*IntIMP)(id, SEL);
            return ((IntIMP)objc_msgSend)(obj, sel) == 2;
        }
    } @catch (NSException *ex) {}
    return YES;
}

+ (void)setDarkModeEnabled:(BOOL)enabled {
    id obj = [self _styleModeObj];
    if (!obj) return;
    @try {
        SEL sel = NSSelectorFromString(@"setModeValue:");
        if ([obj respondsToSelector:sel]) {
            typedef void (*SetIntIMP)(id, SEL, NSInteger);
            ((SetIntIMP)objc_msgSend)(obj, sel, enabled ? 2 : 1);
        }
    } @catch (NSException *ex) {}
}

+ (BOOL)isLowPowerEnabled {
    return [[NSProcessInfo processInfo] isLowPowerModeEnabled];
}

+ (void)setLowPowerEnabled:(BOOL)enabled {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/CoreDuet.framework/CoreDuet", RTLD_LAZY);
    });
    id saver = CDSharedOf(@"_CDBatterySaver", @"batterySaver");
    if (!saver) return;
    @try {
        SEL sel = NSSelectorFromString(@"setPowerMode:error:");
        if ([saver respondsToSelector:sel]) {
            NSError *err = nil;
            typedef BOOL (*SetPowerIMP)(id, SEL, NSInteger, NSError **);
            ((SetPowerIMP)objc_msgSend)(saver, sel, enabled ? 1 : 0, &err);
        }
    } @catch (NSException *ex) {}
}

+ (id)_radiosPrefs {
    static id gRadios = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/AppSupport.framework/AppSupport", RTLD_LAZY);
        Class cls = NSClassFromString(@"RadiosPreferences");
        if (cls) gRadios = [[cls alloc] init];
    });
    return gRadios;
}

+ (BOOL)isAirplaneModeEnabled {
    id rp = [self _radiosPrefs];
    if (!rp) return NO;
    @try {
        SEL refSel = NSSelectorFromString(@"refresh");
        if ([rp respondsToSelector:refSel]) {
            typedef void (*VoidIMP)(id, SEL);
            ((VoidIMP)objc_msgSend)(rp, refSel);
        }
        SEL sel = NSSelectorFromString(@"airplaneMode");
        if ([rp respondsToSelector:sel]) {
            typedef BOOL (*BoolIMP)(id, SEL);
            return ((BoolIMP)objc_msgSend)(rp, sel);
        }
    } @catch (NSException *ex) {}
    return NO;
}

+ (void)setAirplaneModeEnabled:(BOOL)enabled {
    id rp = [self _radiosPrefs];
    if (!rp) return;
    @try {
        SEL sel = NSSelectorFromString(@"setAirplaneMode:");
        if ([rp respondsToSelector:sel]) {
            typedef void (*SetBoolIMP)(id, SEL, BOOL);
            ((SetBoolIMP)objc_msgSend)(rp, sel, enabled);
        }
        SEL syncSel = NSSelectorFromString(@"synchronize");
        if ([rp respondsToSelector:syncSel]) {
            typedef void (*VoidIMP)(id, SEL);
            ((VoidIMP)objc_msgSend)(rp, syncSel);
        }
    } @catch (NSException *ex) {}
}

+ (BOOL)isRotationLockEnabled {
    id mgr = CDSharedOf(@"SBOrientationLockManager", @"sharedInstance");
    if (!mgr) return NO;
    @try {
        SEL sel = NSSelectorFromString(@"isUserLocked");
        if ([mgr respondsToSelector:sel]) {
            typedef BOOL (*BoolIMP)(id, SEL);
            return ((BoolIMP)objc_msgSend)(mgr, sel);
        }
    } @catch (NSException *ex) {}
    return NO;
}

+ (void)setRotationLockEnabled:(BOOL)enabled {
    id mgr = CDSharedOf(@"SBOrientationLockManager", @"sharedInstance");
    if (!mgr) return;
    @try {
        SEL sel = NSSelectorFromString(enabled ? @"lock" : @"unlock");
        if ([mgr respondsToSelector:sel]) {
            typedef void (*VoidIMP)(id, SEL);
            ((VoidIMP)objc_msgSend)(mgr, sel);
        }
    } @catch (NSException *ex) {}
}

+ (id)_blueLightClient {
    static id gBlueLight = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY);
        Class cls = NSClassFromString(@"CBBlueLightClient");
        if (cls) gBlueLight = [[cls alloc] init];
    });
    return gBlueLight;
}

+ (BOOL)isNightShiftEnabled {
    id client = [self _blueLightClient];
    if (!client) return NO;
    @try {
        SEL sel = NSSelectorFromString(@"getBlueLightStatus:");
        if ([client respondsToSelector:sel]) {
            CDBlueLightStatusData st;
            memset(&st, 0, sizeof(st));
            typedef BOOL (*GetStatusIMP)(id, SEL, CDBlueLightStatusData *);
            if (((GetStatusIMP)objc_msgSend)(client, sel, &st)) return st.enabled;
        }
    } @catch (NSException *ex) {}
    return NO;
}

+ (void)setNightShiftEnabled:(BOOL)enabled {
    id client = [self _blueLightClient];
    if (!client) return;
    @try {
        SEL sel = NSSelectorFromString(@"setEnabled:");
        if ([client respondsToSelector:sel]) {
            typedef BOOL (*SetBoolIMP)(id, SEL, BOOL);
            ((SetBoolIMP)objc_msgSend)(client, sel, enabled);
        }
    } @catch (NSException *ex) {}
}

#pragma mark - Do Not Disturb / Focus (DNDStateService + DNDModeAssertionService)

+ (void)_loadDNDFramework {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/DoNotDisturb.framework/DoNotDisturb", RTLD_LAZY);
    });
}

+ (id)_dndAssertionService {
    static id gSvc = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [self _loadDNDFramework];
        Class cls = NSClassFromString(@"DNDModeAssertionService");
        SEL sel = NSSelectorFromString(@"serviceForClientIdentifier:");
        if (cls && [cls respondsToSelector:sel]) {
            @try {
                typedef id (*SvcIMP)(id, SEL, NSString *);
                gSvc = ((SvcIMP)objc_msgSend)(cls, sel, @"com.apple.donotdisturb.control-center.module");
            } @catch (NSException *ex) {}
        }
    });
    return gSvc;
}

+ (id)_dndStateService {
    static id gStateSvc = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [self _loadDNDFramework];
        Class cls = NSClassFromString(@"DNDStateService");
        SEL sel = NSSelectorFromString(@"serviceForClientIdentifier:");
        if (cls && [cls respondsToSelector:sel]) {
            @try {
                typedef id (*SvcIMP)(id, SEL, NSString *);
                gStateSvc = ((SvcIMP)objc_msgSend)(cls, sel, @"com.apple.donotdisturb.control-center.module");
            } @catch (NSException *ex) {}
        }
    });
    return gStateSvc;
}

+ (BOOL)isDoNotDisturbEnabled {
    id stateSvc = [self _dndStateService];
    if (stateSvc) {
        @try {
            SEL qSel = NSSelectorFromString(@"queryCurrentStateWithError:");
            if ([stateSvc respondsToSelector:qSel]) {
                NSError *err = nil;
                typedef id (*QueryIMP)(id, SEL, NSError **);
                id state = ((QueryIMP)objc_msgSend)(stateSvc, qSel, &err);
                SEL actSel = NSSelectorFromString(@"isActive");
                if (state && [state respondsToSelector:actSel]) {
                    typedef BOOL (*BoolIMP)(id, SEL);
                    return ((BoolIMP)objc_msgSend)(state, actSel);
                }
            }
        } @catch (NSException *ex) {}
    }

    id svc = [self _dndAssertionService];
    if (!svc) return NO;
    @try {
        SEL sel = NSSelectorFromString(@"activeModeAssertionWithError:");
        if ([svc respondsToSelector:sel]) {
            NSError *err = nil;
            typedef id (*ActIMP)(id, SEL, NSError **);
            return ((ActIMP)objc_msgSend)(svc, sel, &err) != nil;
        }
    } @catch (NSException *ex) {}
    return NO;
}

+ (void)setDoNotDisturbEnabled:(BOOL)enabled {
    id svc = [self _dndAssertionService];
    if (!svc) return;
    @try {
        if (!enabled) {
            SEL invAll = NSSelectorFromString(@"invalidateAllActiveModeAssertionsWithError:");
            SEL invOne = NSSelectorFromString(@"invalidateActiveModeAssertionWithError:");
            NSError *err = nil;
            if ([svc respondsToSelector:invAll]) {
                typedef BOOL (*InvIMP)(id, SEL, NSError **);
                ((InvIMP)objc_msgSend)(svc, invAll, &err);
            } else if ([svc respondsToSelector:invOne]) {
                typedef id (*InvOneIMP)(id, SEL, NSError **);
                ((InvOneIMP)objc_msgSend)(svc, invOne, &err);
            }
        } else {
            Class detCls = NSClassFromString(@"DNDMutableModeAssertionDetails");
            SEL detSel = NSSelectorFromString(@"userRequestedAssertionDetailsWithIdentifier:modeIdentifier:lifetime:");
            if (detCls && [detCls respondsToSelector:detSel]) {
                typedef id (*DetIMP)(id, SEL, NSString *, NSString *, id);
                id details = ((DetIMP)objc_msgSend)(detCls, detSel,
                                                    @"com.apple.control-center.manual-toggle",
                                                    @"com.apple.donotdisturb.mode.default",
                                                    nil);
                SEL takeSel = NSSelectorFromString(@"takeModeAssertionWithDetails:error:");
                if (details && [svc respondsToSelector:takeSel]) {
                    NSError *err = nil;
                    typedef id (*TakeIMP)(id, SEL, id, NSError **);
                    ((TakeIMP)objc_msgSend)(svc, takeSel, details, &err);
                }
            }
        }
    } @catch (NSException *ex) {}
}

#pragma mark - MediaRemote (Live Now Playing)

static void *CDMediaRemoteHandle(void) {
    static void *handle = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    });
    return handle;
}

+ (void)fetchNowPlayingWithCompletion:(void (^)(CDNowPlayingInfo *info))completion {
    if (!completion) return;
    void *h = CDMediaRemoteHandle();
    CDMRGetNowPlayingInfoFunc getInfo = h ? (CDMRGetNowPlayingInfoFunc)dlsym(h, "MRMediaRemoteGetNowPlayingInfo") : NULL;
    CDMRGetNowPlayingIsPlayingFunc getPlay = h ? (CDMRGetNowPlayingIsPlayingFunc)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") : NULL;

    CDNowPlayingInfo *result = [[CDNowPlayingInfo alloc] init];
    if (!getInfo) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
        return;
    }

    getInfo(dispatch_get_main_queue(), ^(CFDictionaryRef infoRef) {
        NSDictionary *dict = (__bridge NSDictionary *)infoRef;
        NSString *title = dict[@"kMRMediaRemoteNowPlayingInfoTitle"];
        NSString *artist = dict[@"kMRMediaRemoteNowPlayingInfoArtist"];
        NSData *artData = dict[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
        NSNumber *rate = dict[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"];

        if (title.length > 0) {
            result.hasMedia = YES;
            result.title = title;
            result.artist = artist ?: @"";
            if ([artData isKindOfClass:[NSData class]] && artData.length > 0) {
                result.artwork = [UIImage imageWithData:artData];
            }
            result.isPlaying = (rate && [rate floatValue] > 0.01f);
        }

        if (getPlay) {
            getPlay(dispatch_get_main_queue(), ^(Boolean isPlaying) {
                result.isPlaying = (BOOL)isPlaying;
                completion(result);
            });
        } else {
            completion(result);
        }
    });
}

+ (void)_sendMediaCommand:(unsigned int)cmd {
    void *h = CDMediaRemoteHandle();
    CDMRSendCommandFunc fn = h ? (CDMRSendCommandFunc)dlsym(h, "MRMediaRemoteSendCommand") : NULL;
    if (fn) fn(cmd, NULL);
}

+ (void)sendMediaTogglePlayPause { [self _sendMediaCommand:2]; }
+ (void)sendMediaNextTrack       { [self _sendMediaCommand:4]; }
+ (void)sendMediaPreviousTrack   { [self _sendMediaCommand:5]; }

#pragma mark - Reliable App / Settings Launch & Respring (iOS 15–17)

+ (void)openAppWithBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return;

    // Method 1: FBSOpenApplicationService (most reliable inside SpringBoard on iOS 15–17!)
    id fbs = CDSharedOf(@"FBSOpenApplicationService", @"serviceWithDefaultShellEndpoint");
    if (fbs) {
        @try {
            SEL openSel = NSSelectorFromString(@"openApplication:withOptions:completion:");
            if ([fbs respondsToSelector:openSel]) {
                typedef void (*FBSOpenIMP)(id, SEL, NSString *, id, void (^)(id, NSError *));
                ((FBSOpenIMP)objc_msgSend)(fbs, openSel, bundleID, nil, ^(id proc, NSError *err) {});
                return;
            }
        } @catch (NSException *ex) {}
    }

    // Method 2: LSApplicationWorkspace fallback
    id ws = CDSharedOf(@"LSApplicationWorkspace", @"defaultWorkspace");
    if (ws) {
        @try {
            SEL sel = NSSelectorFromString(@"openApplicationWithBundleID:");
            if ([ws respondsToSelector:sel]) {
                typedef BOOL (*OpenIMP)(id, SEL, NSString *);
                ((OpenIMP)objc_msgSend)(ws, sel, bundleID);
            }
        } @catch (NSException *ex) {}
    }
}

+ (void)openSystemURLString:(NSString *)urlString {
    if (urlString.length == 0) return;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;

    id ws = CDSharedOf(@"LSApplicationWorkspace", @"defaultWorkspace");
    if (ws) {
        @try {
            SEL sel = NSSelectorFromString(@"openSensitiveURL:withOptions:");
            if ([ws respondsToSelector:sel]) {
                typedef BOOL (*OpenURLIMP)(id, SEL, NSURL *, NSDictionary *);
                if (((OpenURLIMP)objc_msgSend)(ws, sel, url, nil)) {
                    return;
                }
            }
        } @catch (NSException *ex) {}
    }

    // Fallback: open Settings app directly if deep-link didn't route
    if ([urlString hasPrefix:@"App-Prefs:"] || [urlString hasPrefix:@"prefs:"]) {
        [self openAppWithBundleID:@"com.apple.Preferences"];
    } else {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

+ (void)performRespring {
    // Method 1: Native FrontBoard SpringBoard clean relaunch (works on 100% of rootless & rootful jailbreaks!)
    id fbSys = CDSharedOf(@"FBSystemService", @"sharedInstance");
    if (fbSys) {
        @try {
            SEL exitSel = NSSelectorFromString(@"exitAndRelaunch:");
            if ([fbSys respondsToSelector:exitSel]) {
                typedef void (*ExitIMP)(id, SEL, BOOL);
                ((ExitIMP)objc_msgSend)(fbSys, exitSel, YES);
                return;
            }
        } @catch (NSException *ex) {}
    }

    // Method 2: sbreload / killall fallback
    pid_t pid;
    const char *sbreloadPath = ROOT_PATH("/usr/bin/sbreload");
    if (access(sbreloadPath, X_OK) == 0) {
        const char *args[] = {"sbreload", NULL};
        posix_spawn(&pid, sbreloadPath, NULL, NULL, (char *const *)args, environ);
        return;
    }
    const char *killallPath = ROOT_PATH("/usr/bin/killall");
    if (access(killallPath, X_OK) == 0) {
        const char *args[] = {"killall", "-9", "SpringBoard", NULL};
        posix_spawn(&pid, killallPath, NULL, NULL, (char *const *)args, environ);
    }
}

@end
