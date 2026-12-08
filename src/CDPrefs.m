#import "CDPrefs.h"
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>

NSString *const kCDPrefsDomain = @"com.chronodepth.prefs";
NSString *const kCDPrefsReloadNotification = @"com.chronodepth.prefs/ReloadPrefs";
NSString *const kCDPrefsDidChangeLocalNotification = @"CDPrefsDidChangeLocalNotification";

static NSString *const kCDPrefsPlistPath = @"/var/mobile/Library/Preferences/com.chronodepth.prefs.plist";

static CGFloat CDClamp(CGFloat value, CGFloat minVal, CGFloat maxVal) {
    if (isnan(value) || isinf(value)) return minVal;
    if (value < minVal) return minVal;
    if (value > maxVal) return maxVal;
    return value;
}

static void CDDarwinPrefsChangedCallback(CFNotificationCenterRef center,
                                         void *observer,
                                         CFStringRef name,
                                         const void *object,
                                         CFDictionaryRef userInfo) {
    [[CDPrefs sharedPrefs] reload];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kCDPrefsDidChangeLocalNotification object:nil];
    });
}

@interface CDPrefs ()
@property (nonatomic, assign, readwrite) BOOL enabled;

@property (nonatomic, assign, readwrite) CGFloat heightScale;
@property (nonatomic, assign, readwrite) CGFloat widthScale;
@property (nonatomic, assign, readwrite) CGFloat uniformScale;
@property (nonatomic, assign, readwrite) CDStretchAnchor stretchAnchor;
@property (nonatomic, assign, readwrite) CGFloat offsetX;
@property (nonatomic, assign, readwrite) CGFloat offsetY;
@property (nonatomic, assign, readwrite) CGFloat rotationDegrees;
@property (nonatomic, assign, readwrite) BOOL autoPushWidgets;
@property (nonatomic, assign, readwrite) CGFloat widgetOffsetY;

@property (nonatomic, assign, readwrite) CDDepthMode depthMode;
@property (nonatomic, assign, readwrite) BOOL bypassDepthLimits;
@property (nonatomic, assign, readwrite) CGFloat depthOpacity;
@property (nonatomic, assign, readwrite) CDLayerPriority layerPriority;

@property (nonatomic, assign, readwrite) CGFloat clockOpacity;
@property (nonatomic, assign, readwrite) BOOL depthShadowEnabled;
@property (nonatomic, assign, readwrite) CGFloat shadowOpacity;
@property (nonatomic, assign, readwrite) CGFloat shadowRadius;

@property (nonatomic, assign) BOOL observing;
@end

@implementation CDPrefs

+ (instancetype)sharedPrefs {
    static CDPrefs *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[CDPrefs alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self reload];
    }
    return self;
}

- (id)_valueForKey:(NSString *)key fallbackDict:(NSDictionary *)dict {
    CFPropertyListRef cfVal = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kCDPrefsDomain);
    if (cfVal != NULL) {
        return CFBridgingRelease(cfVal);
    }
    return dict[key];
}

- (BOOL)_boolForKey:(NSString *)key defaultValue:(BOOL)def dict:(NSDictionary *)dict {
    id val = [self _valueForKey:key fallbackDict:dict];
    if ([val respondsToSelector:@selector(boolValue)]) {
        return [val boolValue];
    }
    return def;
}

- (NSInteger)_intForKey:(NSString *)key defaultValue:(NSInteger)def dict:(NSDictionary *)dict {
    id val = [self _valueForKey:key fallbackDict:dict];
    if ([val respondsToSelector:@selector(integerValue)]) {
        return [val integerValue];
    }
    return def;
}

- (CGFloat)_floatForKey:(NSString *)key defaultValue:(CGFloat)def min:(CGFloat)minVal max:(CGFloat)maxVal dict:(NSDictionary *)dict {
    id val = [self _valueForKey:key fallbackDict:dict];
    if ([val respondsToSelector:@selector(doubleValue)]) {
        return CDClamp((CGFloat)[val doubleValue], minVal, maxVal);
    }
    return def;
}

- (void)reload {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kCDPrefsDomain);
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:kCDPrefsPlistPath];

    self.enabled = [self _boolForKey:@"enabled" defaultValue:YES dict:dict];

    self.heightScale = [self _floatForKey:@"heightScale" defaultValue:1.0 min:0.5 max:2.8 dict:dict];
    self.widthScale = [self _floatForKey:@"widthScale" defaultValue:1.0 min:0.5 max:2.0 dict:dict];
    self.uniformScale = [self _floatForKey:@"uniformScale" defaultValue:1.0 min:0.5 max:2.0 dict:dict];
    self.stretchAnchor = (CDStretchAnchor)[self _intForKey:@"stretchAnchor" defaultValue:CDStretchAnchorTop dict:dict];
    self.offsetX = [self _floatForKey:@"offsetX" defaultValue:0.0 min:-150.0 max:150.0 dict:dict];
    self.offsetY = [self _floatForKey:@"offsetY" defaultValue:0.0 min:-200.0 max:250.0 dict:dict];
    self.rotationDegrees = [self _floatForKey:@"rotationDegrees" defaultValue:0.0 min:-45.0 max:45.0 dict:dict];
    self.autoPushWidgets = [self _boolForKey:@"autoPushWidgets" defaultValue:YES dict:dict];
    self.widgetOffsetY = [self _floatForKey:@"widgetOffsetY" defaultValue:0.0 min:-100.0 max:250.0 dict:dict];

    self.depthMode = (CDDepthMode)[self _intForKey:@"depthMode" defaultValue:CDDepthModeSystem dict:dict];
    self.bypassDepthLimits = [self _boolForKey:@"bypassDepthLimits" defaultValue:YES dict:dict];
    self.depthOpacity = [self _floatForKey:@"depthOpacity" defaultValue:1.0 min:0.0 max:1.0 dict:dict];
    self.layerPriority = (CDLayerPriority)[self _intForKey:@"layerPriority" defaultValue:CDLayerPriorityAuto dict:dict];

    self.clockOpacity = [self _floatForKey:@"clockOpacity" defaultValue:1.0 min:0.1 max:1.0 dict:dict];
    self.depthShadowEnabled = [self _boolForKey:@"depthShadowEnabled" defaultValue:NO dict:dict];
    self.shadowOpacity = [self _floatForKey:@"shadowOpacity" defaultValue:0.45 min:0.0 max:1.0 dict:dict];
    self.shadowRadius = [self _floatForKey:@"shadowRadius" defaultValue:10.0 min:0.0 max:30.0 dict:dict];
}

- (void)startObservingDarwinNotifications {
    if (self.observing) return;
    self.observing = YES;
    CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge const void *)self,
        CDDarwinPrefsChangedCallback,
        (__bridge CFStringRef)kCDPrefsReloadNotification,
        NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately
    );
}

- (CGAffineTransform)clockTransformForBounds:(CGRect)bounds {
    if (!self.enabled) {
        return CGAffineTransformIdentity;
    }

    CGFloat sx = self.uniformScale * self.widthScale;
    CGFloat sy = self.uniformScale * self.heightScale;
    CGFloat height = CGRectGetHeight(bounds);

    CGFloat anchorDy = 0.0;
    switch (self.stretchAnchor) {
        case CDStretchAnchorTop:
            anchorDy = height * (sy - 1.0) * 0.5;
            break;
        case CDStretchAnchorBottom:
            anchorDy = -height * (sy - 1.0) * 0.5;
            break;
        case CDStretchAnchorCenter:
        default:
            anchorDy = 0.0;
            break;
    }

    CGFloat tx = self.offsetX;
    CGFloat ty = self.offsetY + anchorDy;
    CGFloat rad = self.rotationDegrees * (CGFloat)M_PI / 180.0;

    CGAffineTransform transform = CGAffineTransformMakeTranslation(tx, ty);
    if (fabs(rad) > 0.0001) {
        transform = CGAffineTransformRotate(transform, rad);
    }
    transform = CGAffineTransformScale(transform, sx, sy);
    return transform;
}

- (CGFloat)effectiveWidgetOffsetYForClockHeight:(CGFloat)clockHeight {
    if (!self.enabled) return 0.0;

    CGFloat extraPush = 0.0;
    if (self.autoPushWidgets) {
        CGFloat sy = self.uniformScale * self.heightScale;
        if (sy > 1.0 && clockHeight > 0.0) {
            if (self.stretchAnchor == CDStretchAnchorTop) {
                extraPush = clockHeight * (sy - 1.0);
            } else if (self.stretchAnchor == CDStretchAnchorCenter) {
                extraPush = clockHeight * (sy - 1.0) * 0.5;
            }
        }
        if (self.offsetY > 0.0) {
            extraPush += self.offsetY;
        }
    }
    return extraPush + self.widgetOffsetY;
}

@end
