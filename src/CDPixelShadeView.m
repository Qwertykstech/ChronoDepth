#import "CDPixelShadeView.h"
#import "CDPrefs.h"
#import "CDWallpaperAnalyzer.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <math.h>

// ============================================================================
// Runtime iOS Hardware / System Toggles (Zero private headers, 100% crash-safe)
// ============================================================================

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

static void CDSetSystemBrightness(CGFloat level) {
    float clamped = (float)MAX(0.01, MIN(1.0, level));
    [UIScreen mainScreen].brightness = clamped;

    static CDBKSDisplayBrightnessSetFunc bksSet = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY);
        if (handle) {
            bksSet = (CDBKSDisplayBrightnessSetFunc)dlsym(handle, "BKSDisplayBrightnessSet");
        }
    });
    if (bksSet) {
        bksSet(clamped, 1);
    }
}

static id CDSharedInstanceOfClass(NSString *className, NSString *selectorName) {
    Class cls = NSClassFromString(className);
    SEL sel = NSSelectorFromString(selectorName);
    if (!cls || ![cls respondsToSelector:sel]) return nil;
    @try {
        typedef id (*GetterIMP)(id, SEL);
        return ((GetterIMP)objc_msgSend)(cls, sel);
    } @catch (NSException *ex) {
        return nil;
    }
}

// --- Wi-Fi ---
static BOOL CDGetWiFiEnabled(NSString **outSSID) {
    id mgr = CDSharedInstanceOfClass(@"SBWiFiManager", @"sharedInstance");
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

static void CDToggleWiFi(void) {
    id mgr = CDSharedInstanceOfClass(@"SBWiFiManager", @"sharedInstance");
    if (!mgr) return;
    @try {
        BOOL cur = CDGetWiFiEnabled(NULL);
        SEL setSel = NSSelectorFromString(@"setWiFiEnabled:");
        if ([mgr respondsToSelector:setSel]) {
            typedef void (*SetBoolIMP)(id, SEL, BOOL);
            ((SetBoolIMP)objc_msgSend)(mgr, setSel, !cur);
        }
    } @catch (NSException *ex) {}
}

// --- Bluetooth ---
static id CDGetBluetoothManager(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_LAZY);
    });
    return CDSharedInstanceOfClass(@"BluetoothManager", @"sharedInstance");
}

static BOOL CDGetBluetoothEnabled(void) {
    id mgr = CDGetBluetoothManager();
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

static void CDToggleBluetooth(void) {
    id mgr = CDGetBluetoothManager();
    if (!mgr) return;
    @try {
        BOOL next = !CDGetBluetoothEnabled();
        typedef void (*SetBoolIMP)(id, SEL, BOOL);
        SEL pSel = NSSelectorFromString(@"setPowered:");
        if ([mgr respondsToSelector:pSel]) ((SetBoolIMP)objc_msgSend)(mgr, pSel, next);
        SEL eSel = NSSelectorFromString(@"setEnabled:");
        if ([mgr respondsToSelector:eSel]) ((SetBoolIMP)objc_msgSend)(mgr, eSel, next);
    } @catch (NSException *ex) {}
}

// --- Flashlight ---
static BOOL CDGetFlashlightEnabled(void) {
    id fc = CDSharedInstanceOfClass(@"SBUIFlashlightController", @"sharedInstance");
    if (fc) {
        @try {
            SEL sel = NSSelectorFromString(@"level");
            if ([fc respondsToSelector:sel]) {
                typedef NSUInteger (*UIntIMP)(id, SEL);
                return ((UIntIMP)objc_msgSend)(fc, sel) > 0;
            }
        } @catch (NSException *ex) {}
    }
    AVCaptureDevice *dev = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    return dev.hasTorch && (dev.torchMode == AVCaptureTorchModeOn);
}

static void CDToggleFlashlight(void) {
    BOOL next = !CDGetFlashlightEnabled();
    id fc = CDSharedInstanceOfClass(@"SBUIFlashlightController", @"sharedInstance");
    if (fc) {
        @try {
            SEL sel = NSSelectorFromString(@"setLevel:");
            if ([fc respondsToSelector:sel]) {
                typedef void (*SetUIntIMP)(id, SEL, NSUInteger);
                ((SetUIntIMP)objc_msgSend)(fc, sel, next ? 3 : 0);
                return;
            }
        } @catch (NSException *ex) {}
    }
    AVCaptureDevice *dev = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    if (dev.hasTorch) {
        NSError *err = nil;
        if ([dev lockForConfiguration:&err]) {
            dev.torchMode = next ? AVCaptureTorchModeOn : AVCaptureTorchModeOff;
            [dev unlockForConfiguration];
        }
    }
}

// --- Dark Mode ---
static id CDCreateStyleModeObj(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/UIKitServices.framework/UIKitServices", RTLD_LAZY);
    });
    Class cls = NSClassFromString(@"UISUserInterfaceStyleMode");
    if (!cls) return nil;
    @try {
        SEL initSel = NSSelectorFromString(@"initWithDelegate:");
        id obj = [cls alloc];
        if ([obj respondsToSelector:initSel]) {
            typedef id (*InitIMP)(id, SEL, id);
            return ((InitIMP)objc_msgSend)(obj, initSel, nil);
        }
        return [obj init];
    } @catch (NSException *ex) { return nil; }
}

static BOOL CDGetDarkModeEnabled(void) {
    id obj = CDCreateStyleModeObj();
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

static void CDToggleDarkMode(void) {
    id obj = CDCreateStyleModeObj();
    if (!obj) return;
    @try {
        BOOL cur = CDGetDarkModeEnabled();
        SEL sel = NSSelectorFromString(@"setModeValue:");
        if ([obj respondsToSelector:sel]) {
            typedef void (*SetIntIMP)(id, SEL, NSInteger);
            ((SetIntIMP)objc_msgSend)(obj, sel, cur ? 1 : 2);
        }
    } @catch (NSException *ex) {}
}

// --- Low Power Mode ---
static BOOL CDGetLowPowerEnabled(void) {
    return [[NSProcessInfo processInfo] isLowPowerModeEnabled];
}

static void CDToggleLowPower(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/CoreDuet.framework/CoreDuet", RTLD_LAZY);
    });
    id saver = CDSharedInstanceOfClass(@"_CDBatterySaver", @"batterySaver");
    if (!saver) return;
    @try {
        NSInteger nextMode = CDGetLowPowerEnabled() ? 0 : 1;
        SEL sel = NSSelectorFromString(@"setPowerMode:error:");
        if ([saver respondsToSelector:sel]) {
            NSError *err = nil;
            typedef BOOL (*SetPowerIMP)(id, SEL, NSInteger, NSError **);
            ((SetPowerIMP)objc_msgSend)(saver, sel, nextMode, &err);
        }
    } @catch (NSException *ex) {}
}

// --- Airplane Mode ---
static id CDCreateRadiosPrefs(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/AppSupport.framework/AppSupport", RTLD_LAZY);
    });
    Class cls = NSClassFromString(@"RadiosPreferences");
    return cls ? [[cls alloc] init] : nil;
}

static BOOL CDGetAirplaneEnabled(void) {
    id rp = CDCreateRadiosPrefs();
    if (!rp) return NO;
    @try {
        SEL sel = NSSelectorFromString(@"airplaneMode");
        if ([rp respondsToSelector:sel]) {
            typedef BOOL (*BoolIMP)(id, SEL);
            return ((BoolIMP)objc_msgSend)(rp, sel);
        }
    } @catch (NSException *ex) {}
    return NO;
}

static void CDToggleAirplane(void) {
    id rp = CDCreateRadiosPrefs();
    if (!rp) return;
    @try {
        BOOL next = !CDGetAirplaneEnabled();
        SEL sel = NSSelectorFromString(@"setAirplaneMode:");
        if ([rp respondsToSelector:sel]) {
            typedef void (*SetBoolIMP)(id, SEL, BOOL);
            ((SetBoolIMP)objc_msgSend)(rp, sel, next);
        }
    } @catch (NSException *ex) {}
}

// --- Rotation Lock ---
static BOOL CDGetRotationLockEnabled(void) {
    id mgr = CDSharedInstanceOfClass(@"SBOrientationLockManager", @"sharedInstance");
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

static void CDToggleRotationLock(void) {
    id mgr = CDSharedInstanceOfClass(@"SBOrientationLockManager", @"sharedInstance");
    if (!mgr) return;
    @try {
        BOOL locked = CDGetRotationLockEnabled();
        SEL sel = NSSelectorFromString(locked ? @"unlock" : @"lock");
        if ([mgr respondsToSelector:sel]) {
            typedef void (*VoidIMP)(id, SEL);
            ((VoidIMP)objc_msgSend)(mgr, sel);
        }
    } @catch (NSException *ex) {}
}

// --- Night Shift ---
static id CDCreateBlueLightClient(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY);
    });
    Class cls = NSClassFromString(@"CBBlueLightClient");
    return cls ? [[cls alloc] init] : nil;
}

static BOOL CDGetNightShiftEnabled(void) {
    id client = CDCreateBlueLightClient();
    if (!client) return NO;
    @try {
        SEL sel = NSSelectorFromString(@"getBlueLightStatus:");
        if ([client respondsToSelector:sel]) {
            CDBlueLightStatusData st;
            memset(&st, 0, sizeof(st));
            typedef BOOL (*GetStatusIMP)(id, SEL, CDBlueLightStatusData *);
            if (((GetStatusIMP)objc_msgSend)(client, sel, &st)) {
                return st.enabled;
            }
        }
    } @catch (NSException *ex) {}
    return NO;
}

static void CDToggleNightShift(void) {
    id client = CDCreateBlueLightClient();
    if (!client) return;
    @try {
        BOOL next = !CDGetNightShiftEnabled();
        SEL sel = NSSelectorFromString(@"setEnabled:");
        if ([client respondsToSelector:sel]) {
            typedef BOOL (*SetBoolIMP)(id, SEL, BOOL);
            ((SetBoolIMP)objc_msgSend)(client, sel, next);
        }
    } @catch (NSException *ex) {}
}

static void CDOpenAppWithBundleID(NSString *bundleID) {
    id ws = CDSharedInstanceOfClass(@"LSApplicationWorkspace", @"defaultWorkspace");
    if (!ws || bundleID.length == 0) return;
    @try {
        SEL sel = NSSelectorFromString(@"openApplicationWithBundleID:");
        if ([ws respondsToSelector:sel]) {
            typedef BOOL (*OpenIMP)(id, SEL, NSString *);
            ((OpenIMP)objc_msgSend)(ws, sel, bundleID);
        }
    } @catch (NSException *ex) {}
}

// ============================================================================
// Material You Pixel Pill Tile Button
// ============================================================================

@interface CDPixelTileButton : UIControl
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, assign) BOOL tileActive;
@property (nonatomic, copy) NSString *iconOnName;
@property (nonatomic, copy) NSString *iconOffName;
@property (nonatomic, copy) void (^onTap)(void);
- (void)applyActive:(BOOL)active
           subtitle:(NSString *)subtitle
        accentColor:(UIColor *)accent
      inactiveColor:(UIColor *)inactive;
@end

@implementation CDPixelTileButton

- (instancetype)initWithTitle:(NSString *)title iconOn:(NSString *)iconOn iconOff:(NSString *)iconOff {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _iconOnName = [iconOn copy];
        _iconOffName = [iconOff copy] ?: [iconOn copy];
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.layer.cornerRadius = 32.0;
        self.clipsToBounds = YES;

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;
        _iconView.userInteractionEnabled = NO;
        [self addSubview:_iconView];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.text = title;
        _titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _titleLabel.userInteractionEnabled = NO;
        [self addSubview:_titleLabel];

        _subtitleLabel = [[UILabel alloc] init];
        _subtitleLabel.text = @"Выкл.";
        _subtitleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
        _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _subtitleLabel.userInteractionEnabled = NO;
        [self addSubview:_subtitleLabel];

        [NSLayoutConstraint activateConstraints:@[
            [self.heightAnchor constraintEqualToConstant:66.0],

            [_iconView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16.0],
            [_iconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:22.0],
            [_iconView.heightAnchor constraintEqualToConstant:22.0],

            [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:12.0],
            [_titleLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14.0],
            [_titleLabel.bottomAnchor constraintEqualToAnchor:self.centerYAnchor constant:-1.0],

            [_subtitleLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
            [_subtitleLabel.trailingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor],
            [_subtitleLabel.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:1.0]
        ]];

        [self addTarget:self action:@selector(_tapped) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.12 animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.95, 0.95) : CGAffineTransformIdentity;
    }];
}

- (void)_tapped {
    if (self.onTap) self.onTap();
}

- (void)applyActive:(BOOL)active
           subtitle:(NSString *)subtitle
        accentColor:(UIColor *)accent
      inactiveColor:(UIColor *)inactive {
    self.tileActive = active;
    self.subtitleLabel.text = subtitle ?: (active ? @"Вкл." : @"Выкл.");

    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:18.0 weight:UIImageSymbolWeightMedium];
    self.iconView.image = [UIImage systemImageNamed:(active ? self.iconOnName : self.iconOffName) withConfiguration:cfg];

    UIColor *darkInk = [UIColor colorWithRed:0.14 green:0.10 blue:0.11 alpha:1.0];
    UIColor *lightInk = [UIColor colorWithWhite:0.93 alpha:1.0];

    [UIView animateWithDuration:0.22 animations:^{
        self.backgroundColor = active ? accent : inactive;
        // Iconic Material You corner morph: full pill when OFF, softer squircle when ON!
        self.layer.cornerRadius = active ? 22.0 : 33.0;
        self.iconView.tintColor = active ? darkInk : lightInk;
        self.titleLabel.textColor = active ? darkInk : lightInk;
        self.subtitleLabel.textColor = active
            ? [darkInk colorWithAlphaComponent:0.75]
            : [lightInk colorWithAlphaComponent:0.65];
    }];
}

@end

// ============================================================================
// Thick Material You Pill Brightness Bar (Touch-to-Drag!)
// ============================================================================

@interface CDPixelBrightnessBar : UIControl
@property (nonatomic, assign) CGFloat value;
@property (nonatomic, strong) UIView *fillView;
@property (nonatomic, strong) UIImageView *sunIconView;
@property (nonatomic, strong) NSLayoutConstraint *fillWidthConstraint;
@property (nonatomic, copy) void (^onBrightnessChanged)(CGFloat value);
- (void)applyAccentColor:(UIColor *)accent trackColor:(UIColor *)track;
@end

@implementation CDPixelBrightnessBar

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.layer.cornerRadius = 24.0;
        self.clipsToBounds = YES;

        _fillView = [[UIView alloc] init];
        _fillView.layer.cornerRadius = 24.0;
        _fillView.userInteractionEnabled = NO;
        _fillView.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_fillView];

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:18.0 weight:UIImageSymbolWeightSemibold];
        _sunIconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"sun.max.fill" withConfiguration:cfg]];
        _sunIconView.userInteractionEnabled = NO;
        _sunIconView.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_sunIconView];

        _fillWidthConstraint = [_fillView.widthAnchor constraintEqualToConstant:120.0];
        [NSLayoutConstraint activateConstraints:@[
            [self.heightAnchor constraintEqualToConstant:48.0],

            [_fillView.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_fillView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [_fillView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            _fillWidthConstraint,

            [_sunIconView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16.0],
            [_sunIconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_sunIconView.widthAnchor constraintEqualToConstant:22.0],
            [_sunIconView.heightAnchor constraintEqualToConstant:22.0]
        ]];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self _updateFillWidth];
}

- (void)setValue:(CGFloat)value {
    _value = MAX(0.02, MIN(1.0, value));
    [self _updateFillWidth];
}

- (void)_updateFillWidth {
    CGFloat w = CGRectGetWidth(self.bounds);
    if (w <= 1.0) return;
    CGFloat minCap = 48.0;
    self.fillWidthConstraint.constant = minCap + (w - minCap) * self.value;
}

- (void)applyAccentColor:(UIColor *)accent trackColor:(UIColor *)track {
    self.backgroundColor = track;
    self.fillView.backgroundColor = accent;
    self.sunIconView.tintColor = (self.value > 0.85)
        ? [UIColor colorWithRed:0.18 green:0.12 blue:0.13 alpha:1.0]
        : [UIColor colorWithWhite:0.85 alpha:0.9];
}

- (void)_handleTouch:(UITouch *)touch {
    CGFloat x = [touch locationInView:self].x;
    CGFloat w = MAX(1.0, CGRectGetWidth(self.bounds));
    self.value = MAX(0.02, MIN(1.0, x / w));
    if (self.onBrightnessChanged) self.onBrightnessChanged(self.value);
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self _handleTouch:touch];
    return YES;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self _handleTouch:touch];
    return YES;
}

@end

// ============================================================================
// Main Pixel Material You Quick Settings Shade View
// ============================================================================

@interface CDPixelShadeView ()
@property (nonatomic, strong) UIView *dimBackdrop;
@property (nonatomic, strong) UIView *shadeCard;
@property (nonatomic, strong) UIVisualEffectView *glassBlurView;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UILabel *batteryLabel;
@property (nonatomic, strong) CDPixelBrightnessBar *brightnessBar;

@property (nonatomic, strong) CDPixelTileButton *wifiTile;
@property (nonatomic, strong) CDPixelTileButton *btTile;
@property (nonatomic, strong) CDPixelTileButton *torchTile;
@property (nonatomic, strong) CDPixelTileButton *darkTile;
@property (nonatomic, strong) CDPixelTileButton *lpmTile;
@property (nonatomic, strong) CDPixelTileButton *airplaneTile;
@property (nonatomic, strong) CDPixelTileButton *rotTile;
@property (nonatomic, strong) CDPixelTileButton *nightTile;

@property (nonatomic, strong) UIStackView *quickCircleRow;
@property (nonatomic, strong) NSArray<UIButton *> *quickCircleButtons;

@property (nonatomic, strong) NSDateFormatter *timeFmt;
@property (nonatomic, strong) NSDateFormatter *dateFmt;
@end

@implementation CDPixelShadeView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        _timeFmt = [[NSDateFormatter alloc] init];
        _timeFmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _timeFmt.dateFormat = @"HH:mm";

        _dateFmt = [[NSDateFormatter alloc] init];
        _dateFmt.locale = [NSLocale autoupdatingCurrentLocale];
        _dateFmt.dateFormat = @"EEE, d MMM";

        [UIDevice currentDevice].batteryMonitoringEnabled = YES;

        [self _buildLayout];
        [self refreshState];
    }
    return self;
}

- (void)_buildLayout {
    // Dimmed tap-to-dismiss backdrop
    self.dimBackdrop = [[UIView alloc] init];
    self.dimBackdrop.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.48];
    self.dimBackdrop.translatesAutoresizingMaskIntoConstraints = NO;
    UITapGestureRecognizer *bgTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_requestDismiss)];
    [self.dimBackdrop addGestureRecognizer:bgTap];
    [self addSubview:self.dimBackdrop];

    // Main floating rounded dark shade card
    self.shadeCard = [[UIView alloc] init];
    self.shadeCard.layer.cornerRadius = 30.0;
    self.shadeCard.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    self.shadeCard.clipsToBounds = YES;
    self.shadeCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.shadeCard];

    UISwipeGestureRecognizer *swipeUp = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(_requestDismiss)];
    swipeUp.direction = UISwipeGestureRecognizerDirectionUp;
    [self.shadeCard addGestureRecognizer:swipeUp];

    self.glassBlurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    self.glassBlurView.translatesAutoresizingMaskIntoConstraints = NO;
    self.glassBlurView.hidden = YES;
    [self.shadeCard addSubview:self.glassBlurView];

    UIStackView *rootStack = [[UIStackView alloc] init];
    rootStack.axis = UILayoutConstraintAxisVertical;
    rootStack.spacing = 14.0;
    rootStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.shadeCard addSubview:rootStack];

    // --- Header: Time + Date on left, Battery on right ---
    UIView *header = [[UIView alloc] init];
    header.translatesAutoresizingMaskIntoConstraints = NO;

    self.timeLabel = [[UILabel alloc] init];
    self.timeLabel.textColor = [UIColor whiteColor];
    self.timeLabel.font = [UIFont systemFontOfSize:34.0 weight:UIFontWeightLight];
    self.timeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.timeLabel];

    self.dateLabel = [[UILabel alloc] init];
    self.dateLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    self.dateLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    self.dateLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.dateLabel];

    self.batteryLabel = [[UILabel alloc] init];
    self.batteryLabel.textColor = [UIColor colorWithWhite:0.86 alpha:1.0];
    self.batteryLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.5 weight:UIFontWeightSemibold];
    self.batteryLabel.textAlignment = NSTextAlignmentRight;
    self.batteryLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.batteryLabel];

    [NSLayoutConstraint activateConstraints:@[
        [self.timeLabel.topAnchor constraintEqualToAnchor:header.topAnchor],
        [self.timeLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [self.dateLabel.topAnchor constraintEqualToAnchor:self.timeLabel.bottomAnchor constant:2.0],
        [self.dateLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [self.dateLabel.bottomAnchor constraintEqualToAnchor:header.bottomAnchor],
        [self.batteryLabel.centerYAnchor constraintEqualToAnchor:self.dateLabel.centerYAnchor],
        [self.batteryLabel.trailingAnchor constraintEqualToAnchor:header.trailingAnchor]
    ]];
    [rootStack addArrangedSubview:header];

    // --- Thick Pill Brightness Slider ---
    self.brightnessBar = [[CDPixelBrightnessBar alloc] init];
    __weak typeof(self) weakSelf = self;
    self.brightnessBar.onBrightnessChanged = ^(CGFloat val) {
        CDSetSystemBrightness(val);
        __strong typeof(weakSelf) s = weakSelf;
        if (s) {
            CDPrefs *p = [CDPrefs sharedPrefs];
            UIColor *accent = [p resolvedShadeAccentWithAdaptiveAccent:[CDWallpaperAnalyzer sharedAnalyzer].latestResult.adaptiveAccentColor];
            [s.brightnessBar applyAccentColor:accent trackColor:[p resolvedShadeInactiveTileColor]];
        }
    };
    [rootStack addArrangedSubview:self.brightnessBar];

    // --- 4x2 Grid of Functional Pixel Pill Tiles ---
    self.wifiTile = [[CDPixelTileButton alloc] initWithTitle:@"Wi-Fi" iconOn:@"wifi" iconOff:@"wifi.slash"];
    self.btTile = [[CDPixelTileButton alloc] initWithTitle:@"Bluetooth" iconOn:@"dot.radiowaves.left.and.right" iconOff:@"dot.radiowaves.left.and.right"];
    self.torchTile = [[CDPixelTileButton alloc] initWithTitle:@"Фонарик" iconOn:@"flashlight.on.fill" iconOff:@"flashlight.off.fill"];
    self.darkTile = [[CDPixelTileButton alloc] initWithTitle:@"Тёмная тема" iconOn:@"circle.lefthalf.filled" iconOff:@"circle.lefthalf.filled"];
    self.lpmTile = [[CDPixelTileButton alloc] initWithTitle:@"Энергосб." iconOn:@"bolt.fill" iconOff:@"battery.75"];
    self.airplaneTile = [[CDPixelTileButton alloc] initWithTitle:@"Авиарежим" iconOn:@"airplane" iconOff:@"airplane"];
    self.rotTile = [[CDPixelTileButton alloc] initWithTitle:@"Ориентация" iconOn:@"lock.rotation" iconOff:@"lock.open.rotation"];
    self.nightTile = [[CDPixelTileButton alloc] initWithTitle:@"Ночной свет" iconOn:@"moon.stars.fill" iconOff:@"moon"];

    self.wifiTile.onTap = ^{ CDToggleWiFi(); [weakSelf _delayedRefresh]; };
    self.btTile.onTap = ^{ CDToggleBluetooth(); [weakSelf _delayedRefresh]; };
    self.torchTile.onTap = ^{ CDToggleFlashlight(); [weakSelf _delayedRefresh]; };
    self.darkTile.onTap = ^{ CDToggleDarkMode(); [weakSelf _delayedRefresh]; };
    self.lpmTile.onTap = ^{ CDToggleLowPower(); [weakSelf _delayedRefresh]; };
    self.airplaneTile.onTap = ^{ CDToggleAirplane(); [weakSelf _delayedRefresh]; };
    self.rotTile.onTap = ^{ CDToggleRotationLock(); [weakSelf _delayedRefresh]; };
    self.nightTile.onTap = ^{ CDToggleNightShift(); [weakSelf _delayedRefresh]; };

    NSArray *rows = @[
        @[ self.wifiTile, self.btTile ],
        @[ self.torchTile, self.darkTile ],
        @[ self.lpmTile, self.airplaneTile ],
        @[ self.rotTile, self.nightTile ]
    ];
    for (NSArray<UIView *> *pair in rows) {
        UIStackView *rowStack = [[UIStackView alloc] initWithArrangedSubviews:pair];
        rowStack.axis = UILayoutConstraintAxisHorizontal;
        rowStack.distribution = UIStackViewDistributionFillEqually;
        rowStack.spacing = 10.0;
        [rootStack addArrangedSubview:rowStack];
    }

    // --- Compact Circular Quick-Launch Row (Photo 2 style!) ---
    self.quickCircleRow = [[UIStackView alloc] init];
    self.quickCircleRow.axis = UILayoutConstraintAxisHorizontal;
    self.quickCircleRow.distribution = UIStackViewDistributionEqualSpacing;
    self.quickCircleRow.alignment = UIStackViewAlignmentCenter;

    NSArray<NSDictionary *> *quickItems = @[
        @{ @"icon": @"camera.fill", @"bundle": @"com.apple.camera" },
        @{ @"icon": @"plus.forwardslash.minus", @"bundle": @"com.apple.calculator" },
        @{ @"icon": @"timer", @"bundle": @"com.apple.mobiletimer" },
        @{ @"icon": @"gearshape.fill", @"bundle": @"com.apple.Preferences" }
    ];
    NSMutableArray<UIButton *> *cBtns = [NSMutableArray array];
    for (NSUInteger i = 0; i < quickItems.count; i++) {
        UIButton *cb = [UIButton buttonWithType:UIButtonTypeCustom];
        cb.tag = (NSInteger)i;
        cb.layer.cornerRadius = 26.0;
        cb.translatesAutoresizingMaskIntoConstraints = NO;
        [cb.widthAnchor constraintEqualToConstant:52.0].active = YES;
        [cb.heightAnchor constraintEqualToConstant:52.0].active = YES;
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:19.0 weight:UIImageSymbolWeightMedium];
        [cb setImage:[UIImage systemImageNamed:quickItems[i][@"icon"] withConfiguration:cfg] forState:UIControlStateNormal];
        cb.tintColor = [UIColor colorWithWhite:0.92 alpha:1.0];
        [cb addTarget:self action:@selector(_quickCircleTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.quickCircleRow addArrangedSubview:cb];
        [cBtns addObject:cb];
    }
    self.quickCircleButtons = cBtns;
    [rootStack addArrangedSubview:self.quickCircleRow];

    // Grabber pill at bottom of shade
    UIView *grabberWrap = [[UIView alloc] init];
    grabberWrap.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *grabber = [[UIView alloc] init];
    grabber.backgroundColor = [UIColor colorWithWhite:0.42 alpha:1.0];
    grabber.layer.cornerRadius = 2.0;
    grabber.translatesAutoresizingMaskIntoConstraints = NO;
    [grabberWrap addSubview:grabber];
    [NSLayoutConstraint activateConstraints:@[
        [grabberWrap.heightAnchor constraintEqualToConstant:10.0],
        [grabber.centerXAnchor constraintEqualToAnchor:grabberWrap.centerXAnchor],
        [grabber.centerYAnchor constraintEqualToAnchor:grabberWrap.centerYAnchor],
        [grabber.widthAnchor constraintEqualToConstant:40.0],
        [grabber.heightAnchor constraintEqualToConstant:4.0]
    ]];
    [rootStack addArrangedSubview:grabberWrap];

    [NSLayoutConstraint activateConstraints:@[
        [self.dimBackdrop.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.dimBackdrop.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.dimBackdrop.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.dimBackdrop.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

        [self.shadeCard.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.shadeCard.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.shadeCard.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],

        [self.glassBlurView.topAnchor constraintEqualToAnchor:self.shadeCard.topAnchor],
        [self.glassBlurView.leadingAnchor constraintEqualToAnchor:self.shadeCard.leadingAnchor],
        [self.glassBlurView.trailingAnchor constraintEqualToAnchor:self.shadeCard.trailingAnchor],
        [self.glassBlurView.bottomAnchor constraintEqualToAnchor:self.shadeCard.bottomAnchor],

        [rootStack.topAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.topAnchor constant:10.0],
        [rootStack.leadingAnchor constraintEqualToAnchor:self.shadeCard.leadingAnchor constant:16.0],
        [rootStack.trailingAnchor constraintEqualToAnchor:self.shadeCard.trailingAnchor constant:-16.0],
        [rootStack.bottomAnchor constraintEqualToAnchor:self.shadeCard.bottomAnchor constant:-14.0]
    ]];
}

- (void)_quickCircleTapped:(UIButton *)btn {
    NSArray<NSString *> *bundles = @[
        @"com.apple.camera",
        @"com.apple.calculator",
        @"com.apple.mobiletimer",
        @"com.apple.Preferences"
    ];
    if (btn.tag >= 0 && btn.tag < (NSInteger)bundles.count) {
        [self _requestDismiss];
        NSString *bid = bundles[(NSUInteger)btn.tag];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            CDOpenAppWithBundleID(bid);
        });
    }
}

- (void)_requestDismiss {
    if (self.onRequestDismiss) self.onRequestDismiss();
}

- (void)_delayedRefresh {
    [self refreshState];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshState];
    });
}

- (void)refreshState {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    UIColor *adaptive = [CDWallpaperAnalyzer sharedAnalyzer].latestResult.adaptiveAccentColor;
    UIColor *accent = [prefs resolvedShadeAccentWithAdaptiveAccent:adaptive];
    UIColor *inactive = [prefs resolvedShadeInactiveTileColor];

    // Backdrop style
    if (prefs.shadeBackdrop == CDShadeBackdropGlass) {
        self.glassBlurView.hidden = NO;
        self.shadeCard.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    } else if (prefs.shadeBackdrop == CDShadeBackdropGraphite) {
        self.glassBlurView.hidden = YES;
        self.shadeCard.backgroundColor = [UIColor colorWithRed:0.08 green:0.085 blue:0.10 alpha:1.0];
    } else {
        self.glassBlurView.hidden = YES;
        self.shadeCard.backgroundColor = [UIColor colorWithRed:0.02 green:0.02 blue:0.025 alpha:1.0];
    }

    // Live clock, date, battery
    NSDate *now = [NSDate date];
    self.timeLabel.text = [self.timeFmt stringFromDate:now];
    NSString *dStr = [self.dateFmt stringFromDate:now];
    if (dStr.length > 0) {
        dStr = [NSString stringWithFormat:@"%@%@", [[dStr substringToIndex:1] uppercaseString], [dStr substringFromIndex:1]];
    }
    self.dateLabel.text = dStr;

    float batt = [UIDevice currentDevice].batteryLevel;
    int pct = (batt >= 0.0f) ? (int)llroundf(batt * 100.0f) : 100;
    BOOL charging = ([UIDevice currentDevice].batteryState == UIDeviceBatteryStateCharging ||
                     [UIDevice currentDevice].batteryState == UIDeviceBatteryStateFull);
    self.batteryLabel.text = charging ? [NSString stringWithFormat:@"⚡ %d%%", pct] : [NSString stringWithFormat:@"🔋 %d%%", pct];

    // Brightness bar
    self.brightnessBar.value = [UIScreen mainScreen].brightness;
    [self.brightnessBar applyAccentColor:accent trackColor:inactive];

    // Live system toggle states
    NSString *ssid = nil;
    BOOL wifiOn = CDGetWiFiEnabled(&ssid);
    [self.wifiTile applyActive:wifiOn subtitle:(wifiOn ? (ssid.length ? ssid : @"Вкл.") : @"Выкл.") accentColor:accent inactiveColor:inactive];

    BOOL btOn = CDGetBluetoothEnabled();
    [self.btTile applyActive:btOn subtitle:(btOn ? @"Вкл." : @"Выкл.") accentColor:accent inactiveColor:inactive];

    BOOL torchOn = CDGetFlashlightEnabled();
    [self.torchTile applyActive:torchOn subtitle:(torchOn ? @"Вкл." : @"Выкл.") accentColor:accent inactiveColor:inactive];

    BOOL darkOn = CDGetDarkModeEnabled();
    [self.darkTile applyActive:darkOn subtitle:(darkOn ? @"Тёмная" : @"Светлая") accentColor:accent inactiveColor:inactive];

    BOOL lpmOn = CDGetLowPowerEnabled();
    [self.lpmTile applyActive:lpmOn subtitle:(lpmOn ? @"Вкл." : @"Выкл.") accentColor:accent inactiveColor:inactive];

    BOOL airOn = CDGetAirplaneEnabled();
    [self.airplaneTile applyActive:airOn subtitle:(airOn ? @"Вкл." : @"Выкл.") accentColor:accent inactiveColor:inactive];

    BOOL rotOn = CDGetRotationLockEnabled();
    [self.rotTile applyActive:rotOn subtitle:(rotOn ? @"Заблок." : @"Авто") accentColor:accent inactiveColor:inactive];

    BOOL nightOn = CDGetNightShiftEnabled();
    [self.nightTile applyActive:nightOn subtitle:(nightOn ? @"Вкл." : @"Выкл.") accentColor:accent inactiveColor:inactive];

    // Quick circular row
    self.quickCircleRow.hidden = !prefs.shadeShowQuickRow;
    for (UIButton *cb in self.quickCircleButtons) {
        cb.backgroundColor = inactive;
    }
}

@end
