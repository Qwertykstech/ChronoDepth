#import "CDPrefs.h"
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>

NSString *const kCDPrefsDomain = @"com.chronodepth.prefs";
NSString *const kCDPrefsReloadNotification = @"com.chronodepth.prefs/ReloadPrefs";
NSString *const kCDPrefsRescanWallpaperNotification = @"com.chronodepth.prefs/RescanWallpaper";
NSString *const kCDPrefsDidChangeLocalNotification = @"CDPrefsDidChangeLocalNotification";
NSString *const kCDCustomWallpaperPath = @"/var/mobile/Library/Preferences/com.chronodepth.wallpaper.jpg";

static NSString *const kCDPrefsPlistPath = @"/var/mobile/Library/Preferences/com.chronodepth.prefs.plist";

static CGFloat CDClamp(CGFloat value, CGFloat minVal, CGFloat maxVal) {
    if (isnan(value) || isinf(value)) return minVal;
    if (value < minVal) return minVal;
    if (value > maxVal) return maxVal;
    return value;
}

static UIColor *CDColorFromHexString(NSString *hexString) {
    if (![hexString isKindOfClass:[NSString class]] || hexString.length == 0) {
        return [UIColor whiteColor];
    }
    NSString *cleaned = [[hexString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                         stringByReplacingOccurrencesOfString:@"#" withString:@""];
    if (cleaned.length == 3) {
        unichar c0 = [cleaned characterAtIndex:0];
        unichar c1 = [cleaned characterAtIndex:1];
        unichar c2 = [cleaned characterAtIndex:2];
        cleaned = [NSString stringWithFormat:@"%C%C%C%C%C%C", c0, c0, c1, c1, c2, c2];
    }
    if (cleaned.length != 6) {
        return [UIColor whiteColor];
    }
    unsigned int rgb = 0;
    NSScanner *scanner = [NSScanner scannerWithString:cleaned];
    if (![scanner scanHexInt:&rgb]) {
        return [UIColor whiteColor];
    }
    CGFloat r = ((rgb >> 16) & 0xFF) / 255.0;
    CGFloat g = ((rgb >> 8) & 0xFF) / 255.0;
    CGFloat b = (rgb & 0xFF) / 255.0;
    return [UIColor colorWithRed:r green:g blue:b alpha:1.0];
}

static void CDDarwinPrefsChangedCallback(CFNotificationCenterRef center,
                                         void *observer,
                                         CFStringRef name,
                                         const void *object,
                                         CFDictionaryRef userInfo) {
    BOOL isRescan = CFEqual(name, (__bridge CFStringRef)kCDPrefsRescanWallpaperNotification);
    [[CDPrefs sharedPrefs] reload];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kCDPrefsDidChangeLocalNotification
                                                            object:nil
                                                          userInfo:@{ @"rescan": @(isRescan) }];
    });
}

@interface CDPrefs ()
@property (nonatomic, assign, readwrite) BOOL enabled;

@property (nonatomic, assign, readwrite) CDClockStyle clockStyle;
@property (nonatomic, assign, readwrite) CDMaterialStyle materialStyle;
@property (nonatomic, assign, readwrite) CGFloat fontWeight;
@property (nonatomic, assign, readwrite) CGFloat clockHeight;
@property (nonatomic, assign, readwrite) CGFloat clockScale;
@property (nonatomic, assign, readwrite) CGFloat offsetX;
@property (nonatomic, assign, readwrite) CGFloat offsetY;
@property (nonatomic, assign, readwrite) BOOL showDate;
@property (nonatomic, assign, readwrite) CDTimeFormat timeFormat;

@property (nonatomic, assign, readwrite) CDColorPreset colorPreset;
@property (nonatomic, copy, readwrite) NSString *customHexColor;
@property (nonatomic, assign, readwrite) CGFloat clockOpacity;
@property (nonatomic, assign, readwrite) CGFloat shadowStrength;

@property (nonatomic, assign, readwrite) BOOL contourEnabled;
@property (nonatomic, assign, readwrite) CGFloat contourStrength;
@property (nonatomic, assign, readwrite) CGFloat contourGap;

@property (nonatomic, assign, readwrite) BOOL universalDepthEnabled;
@property (nonatomic, assign, readwrite) CGFloat depthOpacity;
@property (nonatomic, assign, readwrite) CGFloat depthSensitivity;
@property (nonatomic, assign, readwrite) CGFloat depthFeather;
@property (nonatomic, assign, readwrite) CDLayerPriority layerPriority;
@property (nonatomic, assign, readwrite) BOOL useCustomWallpaperImage;

@property (nonatomic, assign, readwrite) BOOL hideLockScreenNotifications;
@property (nonatomic, assign, readwrite) BOOL hideNoNotificationsText;

@property (nonatomic, assign, readwrite) BOOL pixelControlCenterEnabled;
@property (nonatomic, assign, readwrite) CDShadeTheme shadeTheme;
@property (nonatomic, assign, readwrite) CDShadeBackdrop shadeBackdrop;
@property (nonatomic, assign, readwrite) BOOL shadeShowQuickRow;
@property (nonatomic, assign, readwrite) BOOL pixelPasscodeEnabled;

@property (nonatomic, assign, readwrite) BOOL duoTiltEnabled;
@property (nonatomic, assign, readwrite) CDDuoHingeMode duoHingeMode;
@property (nonatomic, assign, readwrite) CGFloat duoIntensity;
@property (nonatomic, assign, readwrite) CGFloat duoFrostStrength;
@property (nonatomic, assign, readwrite) CGFloat duoGlassSheen;
@property (nonatomic, assign, readwrite) BOOL duoUnfoldOnWake;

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

- (NSString *)_stringForKey:(NSString *)key defaultValue:(NSString *)def dict:(NSDictionary *)dict {
    id val = [self _valueForKey:key fallbackDict:dict];
    if ([val isKindOfClass:[NSString class]] && [(NSString *)val length] > 0) {
        return val;
    }
    return def;
}

- (void)reload {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kCDPrefsDomain);
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:kCDPrefsPlistPath];

    self.enabled = [self _boolForKey:@"enabled" defaultValue:YES dict:dict];

    self.clockStyle = (CDClockStyle)[self _intForKey:@"clockStyle" defaultValue:CDClockStyleIOS26Tall dict:dict];
    self.materialStyle = (CDMaterialStyle)[self _intForKey:@"materialStyle" defaultValue:CDMaterialStyleGlass dict:dict];
    self.fontWeight = [self _floatForKey:@"fontWeight" defaultValue:0.35 min:-0.8 max:0.8 dict:dict];
    self.clockHeight = [self _floatForKey:@"clockHeight" defaultValue:1.75 min:0.7 max:2.8 dict:dict];
    self.clockScale = [self _floatForKey:@"clockScale" defaultValue:1.0 min:0.6 max:1.6 dict:dict];
    self.offsetX = [self _floatForKey:@"offsetX" defaultValue:0.0 min:-120.0 max:120.0 dict:dict];
    self.offsetY = [self _floatForKey:@"offsetY" defaultValue:0.0 min:-120.0 max:220.0 dict:dict];
    self.showDate = [self _boolForKey:@"showDate" defaultValue:YES dict:dict];
    self.timeFormat = (CDTimeFormat)[self _intForKey:@"timeFormat" defaultValue:CDTimeFormatAuto dict:dict];

    self.colorPreset = (CDColorPreset)[self _intForKey:@"colorPreset" defaultValue:CDColorPresetWhite dict:dict];
    self.customHexColor = [self _stringForKey:@"customHexColor" defaultValue:@"#FFFFFF" dict:dict];
    self.clockOpacity = [self _floatForKey:@"clockOpacity" defaultValue:0.95 min:0.15 max:1.0 dict:dict];
    self.shadowStrength = [self _floatForKey:@"shadowStrength" defaultValue:0.25 min:0.0 max:1.0 dict:dict];

    self.contourEnabled = [self _boolForKey:@"contourEnabled" defaultValue:YES dict:dict];
    self.contourStrength = [self _floatForKey:@"contourStrength" defaultValue:0.85 min:0.0 max:1.0 dict:dict];
    self.contourGap = [self _floatForKey:@"contourGap" defaultValue:6.0 min:-45.0 max:45.0 dict:dict];

    self.universalDepthEnabled = [self _boolForKey:@"universalDepthEnabled" defaultValue:YES dict:dict];
    self.depthOpacity = [self _floatForKey:@"depthOpacity" defaultValue:1.0 min:0.0 max:1.0 dict:dict];
    self.depthSensitivity = [self _floatForKey:@"depthSensitivity" defaultValue:0.50 min:0.10 max:0.90 dict:dict];
    self.depthFeather = [self _floatForKey:@"depthFeather" defaultValue:1.5 min:0.0 max:6.0 dict:dict];
    self.layerPriority = (CDLayerPriority)[self _intForKey:@"layerPriority" defaultValue:CDLayerPrioritySubjectAboveClock dict:dict];
    self.useCustomWallpaperImage = [self _boolForKey:@"useCustomWallpaperImage" defaultValue:NO dict:dict];

    self.hideLockScreenNotifications = [self _boolForKey:@"hideLockScreenNotifications" defaultValue:NO dict:dict];
    self.hideNoNotificationsText = [self _boolForKey:@"hideNoNotificationsText" defaultValue:YES dict:dict];

    self.pixelControlCenterEnabled = [self _boolForKey:@"pixelControlCenterEnabled" defaultValue:YES dict:dict];
    self.shadeTheme = (CDShadeTheme)[self _intForKey:@"shadeTheme" defaultValue:CDShadeThemePeach dict:dict];
    self.shadeBackdrop = (CDShadeBackdrop)[self _intForKey:@"shadeBackdrop" defaultValue:CDShadeBackdropOLED dict:dict];
    self.shadeShowQuickRow = [self _boolForKey:@"shadeShowQuickRow" defaultValue:YES dict:dict];
    self.pixelPasscodeEnabled = [self _boolForKey:@"pixelPasscodeEnabled" defaultValue:YES dict:dict];

    self.duoTiltEnabled = [self _boolForKey:@"duoTiltEnabled" defaultValue:YES dict:dict];
    self.duoHingeMode = (CDDuoHingeMode)[self _intForKey:@"duoHingeMode" defaultValue:CDDuoHingeModeAutoBidirectional dict:dict];
    self.duoIntensity = [self _floatForKey:@"duoIntensity" defaultValue:1.0 min:0.2 max:1.8 dict:dict];
    self.duoFrostStrength = [self _floatForKey:@"duoFrostStrength" defaultValue:0.80 min:0.0 max:1.0 dict:dict];
    self.duoGlassSheen = [self _floatForKey:@"duoGlassSheen" defaultValue:0.70 min:0.0 max:1.0 dict:dict];
    self.duoUnfoldOnWake = [self _boolForKey:@"duoUnfoldOnWake" defaultValue:YES dict:dict];
}

- (void)startObservingDarwinNotifications {
    if (self.observing) return;
    self.observing = YES;
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(center,
                                    (__bridge const void *)self,
                                    CDDarwinPrefsChangedCallback,
                                    (__bridge CFStringRef)kCDPrefsReloadNotification,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(center,
                                    (__bridge const void *)self,
                                    CDDarwinPrefsChangedCallback,
                                    (__bridge CFStringRef)kCDPrefsRescanWallpaperNotification,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
}

- (UIColor *)resolvedClockColorWithAdaptiveAccent:(UIColor *)adaptiveColor {
    switch (self.colorPreset) {
        case CDColorPresetAdaptive:
            return adaptiveColor ?: [UIColor whiteColor];
        case CDColorPresetCyan:
            return [UIColor colorWithRed:0.55 green:0.91 blue:0.99 alpha:1.0];
        case CDColorPresetSkyBlue:
            return [UIColor colorWithRed:0.66 green:0.78 blue:1.00 alpha:1.0];
        case CDColorPresetLavender:
            return [UIColor colorWithRed:0.85 green:0.71 blue:1.00 alpha:1.0];
        case CDColorPresetPixelCoral:
            return [UIColor colorWithRed:1.00 green:0.65 blue:0.71 alpha:1.0];
        case CDColorPresetWarmCream:
            return [UIColor colorWithRed:0.99 green:0.89 blue:0.75 alpha:1.0];
        case CDColorPresetGold:
            return [UIColor colorWithRed:1.00 green:0.84 blue:0.50 alpha:1.0];
        case CDColorPresetMint:
            return [UIColor colorWithRed:0.60 green:0.96 blue:0.88 alpha:1.0];
        case CDColorPresetCustomHex:
            return CDColorFromHexString(self.customHexColor);
        case CDColorPresetWhite:
        default:
            return [UIColor whiteColor];
    }
}

- (UIColor *)resolvedShadeAccentWithAdaptiveAccent:(UIColor *)adaptiveColor {
    switch (self.shadeTheme) {
        case CDShadeThemeLavender:
            return [UIColor colorWithRed:0.78 green:0.80 blue:1.00 alpha:1.0]; // Periwinkle Pixel Photo 2
        case CDShadeThemeMint:
            return [UIColor colorWithRed:0.72 green:0.95 blue:0.85 alpha:1.0];
        case CDShadeThemeSand:
            return [UIColor colorWithRed:0.99 green:0.89 blue:0.72 alpha:1.0];
        case CDShadeThemeSky:
            return [UIColor colorWithRed:0.73 green:0.89 blue:1.00 alpha:1.0];
        case CDShadeThemeAdaptive:
            return adaptiveColor ?: [UIColor colorWithRed:0.98 green:0.85 blue:0.85 alpha:1.0];
        case CDShadeThemePeach:
        default:
            return [UIColor colorWithRed:0.96 green:0.76 blue:0.62 alpha:1.0]; // Warm Apricot Peach (Android 16 Photo 4)
    }
}

- (UIColor *)resolvedShadeInactiveTileColor {
    if (self.shadeTheme == CDShadeThemePeach || self.shadeTheme == CDShadeThemeSand) {
        return [UIColor colorWithRed:0.15 green:0.11 blue:0.095 alpha:1.0]; // Warm Espresso tile (Photo 4)
    }
    return [UIColor colorWithRed:0.15 green:0.16 blue:0.19 alpha:1.0]; // Cool dark slate tile
}

@end
