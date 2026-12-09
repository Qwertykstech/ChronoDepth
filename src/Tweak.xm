#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "CDPrefs.h"
#import "CDPrivateHeaders.h"
#import "CDWallpaperAnalyzer.h"
#import "CDCustomClockView.h"
#import "CDPixelShadeView.h"
#import <objc/message.h>
#import <math.h>

// ============================================================================
// Stage Container View (hosts Custom Clock + Universal Vision Depth Cutout)
// ============================================================================

@interface CDLockScreenStageView : UIView
@property (nonatomic, strong) CDCustomClockView *clockView;
@property (nonatomic, strong) UIImageView *depthOverlayView;
- (void)applyPreferencesAndResult:(CDWallpaperAnalysisResult *)result;
@end

@implementation CDLockScreenStageView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        _clockView = [[CDCustomClockView alloc] initWithFrame:self.bounds];
        _clockView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_clockView];

        _depthOverlayView = [[UIImageView alloc] initWithFrame:self.bounds];
        _depthOverlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _depthOverlayView.contentMode = UIViewContentModeScaleAspectFill;
        _depthOverlayView.clipsToBounds = YES;
        _depthOverlayView.userInteractionEnabled = NO;
        _depthOverlayView.backgroundColor = [UIColor clearColor];
        [self addSubview:_depthOverlayView];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.clockView.frame = self.bounds;
    self.depthOverlayView.frame = self.bounds;
}

- (void)applyPreferencesAndResult:(CDWallpaperAnalysisResult *)result {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled) {
        self.hidden = YES;
        return;
    }

    self.hidden = NO;
    self.clockView.analysisResult = result;
    [self.clockView reloadConfiguration];

    BOOL showDepth = prefs.universalDepthEnabled && result.hasValidSubject && (result.foregroundCutoutImage != nil);
    self.depthOverlayView.hidden = !showDepth;
    self.depthOverlayView.image = showDepth ? result.foregroundCutoutImage : nil;
    self.depthOverlayView.alpha = showDepth ? prefs.depthOpacity : 0.0;

    // Layer order: Subject above clock (default) vs Clock above subject
    if (prefs.layerPriority == CDLayerPriorityClockAboveSubject) {
        [self bringSubviewToFront:self.clockView];
    } else {
        [self bringSubviewToFront:self.depthOverlayView];
    }
}

@end

// ============================================================================
// Weak Registries & Helpers
// ============================================================================

static NSHashTable *gCoverSheetViews = nil;
static NSHashTable *gStockTimeViews = nil;
static NSHashTable *gStockDisplayViews = nil;
static NSHashTable *gIOS15DateViews = nil;
static NSHashTable *gNativeDepthViews = nil;
static NSHashTable *gNotifHintViews = nil;
static NSHashTable *gNotifListViews = nil;
static NSHashTable *gControlCenterVCs = nil;

static const void *kCDStageViewKey = &kCDStageViewKey;
static const void *kCDApplyingStockHideKey = &kCDApplyingStockHideKey;
static const void *kCDPixelShadeKey = &kCDPixelShadeKey;

static void CDInitRegistries(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gCoverSheetViews = [NSHashTable weakObjectsHashTable];
        gStockTimeViews = [NSHashTable weakObjectsHashTable];
        gStockDisplayViews = [NSHashTable weakObjectsHashTable];
        gIOS15DateViews = [NSHashTable weakObjectsHashTable];
        gNativeDepthViews = [NSHashTable weakObjectsHashTable];
        gNotifHintViews = [NSHashTable weakObjectsHashTable];
        gNotifListViews = [NSHashTable weakObjectsHashTable];
        gControlCenterVCs = [NSHashTable weakObjectsHashTable];
    });
}

static BOOL CDIsDeviceUILocked(void) {
    Class lsm = NSClassFromString(@"SBLockScreenManager");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if (!lsm || ![lsm respondsToSelector:sharedSel]) return YES;
    @try {
        typedef id (*SharedIMP)(id, SEL);
        id inst = ((SharedIMP)objc_msgSend)(lsm, sharedSel);
        SEL lockedSel = NSSelectorFromString(@"isUILocked");
        if (inst && [inst respondsToSelector:lockedSel]) {
            typedef BOOL (*BoolIMP)(id, SEL);
            return ((BoolIMP)objc_msgSend)(inst, lockedSel);
        }
    } @catch (NSException *ex) {}
    return YES;
}

static BOOL CDIsFlagSet(id obj, const void *key) {
    return [objc_getAssociatedObject(obj, key) boolValue];
}

static void CDSetFlag(id obj, const void *key, BOOL val) {
    objc_setAssociatedObject(obj, key, val ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static id CDSafeKVC(id obj, NSString *key) {
    if (!obj || !key) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (NSException *ex) {
        return nil;
    }
}

static void CDApplyStockViewHidden(UIView *view, BOOL shouldHide) {
    if (!view) return;
    CGFloat targetAlpha = shouldHide ? 0.0 : 1.0;
    // Fast-path no-op during frequent SpringBoard layoutSubviews passes
    if (view.hidden == shouldHide && fabs(view.alpha - targetAlpha) < 0.01) {
        return;
    }
    CDSetFlag(view, kCDApplyingStockHideKey, YES);
    view.hidden = shouldHide;
    view.alpha = targetAlpha;
    CDSetFlag(view, kCDApplyingStockHideKey, NO);
}

static void CDRefreshAll(BOOL forceRescan) {
    CDInitRegistries();
    if (forceRescan) {
        [[CDWallpaperAnalyzer sharedAnalyzer] invalidateCache];
    }

    for (CSProminentTimeView *v in [gStockTimeViews allObjects]) {
        if ([v respondsToSelector:@selector(cd_applyHiddenState)]) [v cd_applyHiddenState];
    }
    for (CSProminentDisplayView *v in [gStockDisplayViews allObjects]) {
        if ([v respondsToSelector:@selector(cd_applyHiddenState)]) [v cd_applyHiddenState];
    }
    for (SBFLockScreenDateView *v in [gIOS15DateViews allObjects]) {
        if ([v respondsToSelector:@selector(cd_applyHiddenState)]) [v cd_applyHiddenState];
    }
    for (UIView *v in [gNativeDepthViews allObjects]) {
        if ([v respondsToSelector:@selector(cd_applyNativeDepthSuppression)]) {
            [(CSWallpaperFloatingLayerContainerView *)v cd_applyNativeDepthSuppression];
        }
    }
    for (CSCoverSheetView *cs in [gCoverSheetViews allObjects]) {
        if ([cs respondsToSelector:@selector(cd_refreshStageForceScan:)]) {
            [cs cd_refreshStageForceScan:forceRescan];
        }
    }
    for (NCNotificationListSectionRevealHintView *hv in [gNotifHintViews allObjects]) {
        if ([hv respondsToSelector:@selector(cd_applyHintVisibility)]) [hv cd_applyHintVisibility];
    }
    for (NCNotificationListView *nv in [gNotifListViews allObjects]) {
        if ([nv respondsToSelector:@selector(cd_applyNotificationVisibility)]) [nv cd_applyNotificationVisibility];
    }
    for (CCUIModularControlCenterOverlayViewController *cc in [gControlCenterVCs allObjects]) {
        if ([cc respondsToSelector:@selector(cd_applyPixelShade)]) [cc cd_applyPixelShade];
    }
}

static void CDUpdateAllClockTimes(void) {
    CDInitRegistries();
    for (CSCoverSheetView *cs in [gCoverSheetViews allObjects]) {
        if ([cs respondsToSelector:@selector(cd_updateClockTime)]) {
            [cs cd_updateClockTime];
        }
    }
}

// ============================================================================
// Group 1: CoverSheet Stage Mounting (iOS 15–17)
// ============================================================================

%group CoverSheetStage

%hook CSCoverSheetView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gCoverSheetViews addObject:self];
    [self cd_ensureStageMounted];
    if (self.window) {
        [self cd_refreshStageForceScan:NO];
    }
}

- (void)layoutSubviews {
    %orig;
    CDInitRegistries();
    [gCoverSheetViews addObject:self];
    [self cd_ensureStageMounted];

    CDLockScreenStageView *stage = objc_getAssociatedObject(self, kCDStageViewKey);
    if (stage) {
        stage.frame = self.bounds;
        // Keep stage at index 0 (right above wallpaper, behind notifications/passcode/quick actions)
        if (self.subviews.firstObject != stage) {
            [self sendSubviewToBack:stage];
        }
    }
}

%new
- (void)cd_ensureStageMounted {
    CDLockScreenStageView *stage = objc_getAssociatedObject(self, kCDStageViewKey);
    if (!stage) {
        stage = [[CDLockScreenStageView alloc] initWithFrame:self.bounds];
        objc_setAssociatedObject(self, kCDStageViewKey, stage, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self insertSubview:stage atIndex:0];
    } else if (stage.superview != self) {
        [self insertSubview:stage atIndex:0];
    }
}

%new
- (void)cd_refreshStageForceScan:(BOOL)forceScan {
    [self cd_ensureStageMounted];
    CDLockScreenStageView *stage = objc_getAssociatedObject(self, kCDStageViewKey);
    if (!stage) return;

    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled) {
        stage.hidden = YES;
        return;
    }

    // Apply immediately with latest cached result for instant 60fps UI updates
    CDWallpaperAnalyzer *analyzer = [CDWallpaperAnalyzer sharedAnalyzer];
    [stage applyPreferencesAndResult:analyzer.latestResult];

    // Trigger Vision wallpaper analysis when depth effect, contouring, or adaptive color needs it
    BOOL needsAnalysis = (prefs.universalDepthEnabled ||
                          prefs.contourEnabled ||
                          prefs.colorPreset == CDColorPresetAdaptive);
    if (needsAnalysis) {
        __weak CDLockScreenStageView *weakStage = stage;
        [analyzer analyzeCurrentWallpaperForce:forceScan completion:^(CDWallpaperAnalysisResult *result) {
            __strong CDLockScreenStageView *strongStage = weakStage;
            if (strongStage) {
                [strongStage applyPreferencesAndResult:result];
            }
        }];
    }
}

%new
- (void)cd_updateClockTime {
    CDLockScreenStageView *stage = objc_getAssociatedObject(self, kCDStageViewKey);
    [stage.clockView updateTimeNow];
}

%end

%end

// ============================================================================
// Group 2: Completely Hide Stock Clock on iOS 16–17
// ============================================================================

%group HideStockClockIOS16

%hook CSProminentTimeView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gStockTimeViews addObject:self];
    [self cd_applyHiddenState];
}

- (void)layoutSubviews {
    %orig;
    [self cd_applyHiddenState];
}

- (void)setHidden:(BOOL)hidden {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && [CDPrefs sharedPrefs].enabled) {
        %orig(YES);
        return;
    }
    %orig;
}

- (void)setAlpha:(CGFloat)alpha {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && [CDPrefs sharedPrefs].enabled) {
        %orig(0.0);
        return;
    }
    %orig;
}

%new
- (void)cd_applyHiddenState {
    CDApplyStockViewHidden(self, [CDPrefs sharedPrefs].enabled);
}

%end

%hook CSProminentDisplayView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gStockDisplayViews addObject:self];
    [self cd_applyHiddenState];
}

- (void)layoutSubviews {
    %orig;
    [self cd_applyHiddenState];
}

%new
- (void)cd_applyHiddenState {
    BOOL hideStock = [CDPrefs sharedPrefs].enabled;

    UIView *timeView = [self respondsToSelector:@selector(timeView)] ? self.timeView : CDSafeKVC(self, @"_timeView");
    if ([timeView isKindOfClass:[UIView class]]) {
        CDApplyStockViewHidden(timeView, hideStock);
    }

    UIView *subtitleView = [self respondsToSelector:@selector(subtitleView)] ? self.subtitleView : CDSafeKVC(self, @"_subtitleView");
    if ([subtitleView isKindOfClass:[UIView class]]) {
        CDApplyStockViewHidden(subtitleView, hideStock);
    }
}

%end

%hook CSProminentDisplayViewController

- (void)setDisplayDate:(id)date {
    %orig;
    CDUpdateAllClockTimes();
}

%end

%end

// ============================================================================
// Group 3: Completely Hide Stock Clock on iOS 15
// ============================================================================

%group HideStockClockIOS15

%hook SBFLockScreenDateView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gIOS15DateViews addObject:self];
    [self cd_applyHiddenState];
}

- (void)layoutSubviews {
    %orig;
    [self cd_applyHiddenState];
}

- (void)_updateLabels {
    %orig;
    [self cd_applyHiddenState];
    CDUpdateAllClockTimes();
}

%new
- (void)cd_applyHiddenState {
    BOOL hideStock = [CDPrefs sharedPrefs].enabled;
    NSArray<NSString *> *keys = @[ @"_timeLabel", @"_dateSubtitleView", @"_customSubtitleView" ];
    for (NSString *k in keys) {
        UIView *sub = CDSafeKVC(self, k);
        if ([sub isKindOfClass:[UIView class]]) {
            CDApplyStockViewHidden(sub, hideStock);
        }
    }
}

%end

%end

// ============================================================================
// Group 4: Suppress Native iOS 16–17 Floating Depth Layer when Universal Depth is Active
// (prevents double-cutout artifacts)
// ============================================================================

static BOOL CDShouldSuppressNativeDepth(void) {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    return prefs.enabled && prefs.universalDepthEnabled;
}

%group SuppressNativeDepth

%hook CSWallpaperFloatingLayerContainerView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gNativeDepthViews addObject:self];
    [self cd_applyNativeDepthSuppression];
}

- (void)setHidden:(BOOL)hidden {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && CDShouldSuppressNativeDepth()) {
        %orig(YES);
        return;
    }
    %orig;
}

- (void)setAlpha:(CGFloat)alpha {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && CDShouldSuppressNativeDepth()) {
        %orig(0.0);
        return;
    }
    %orig;
}

%new
- (void)cd_applyNativeDepthSuppression {
    if (CDShouldSuppressNativeDepth()) {
        CDApplyStockViewHidden(self, YES);
    } else {
        CDApplyStockViewHidden(self, NO);
    }
}

%end

%hook PBUIPosterFloatingView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gNativeDepthViews addObject:self];
    [self cd_applyNativeDepthSuppression];
}

- (void)setHidden:(BOOL)hidden {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && CDShouldSuppressNativeDepth()) {
        %orig(YES);
        return;
    }
    %orig;
}

- (void)setAlpha:(CGFloat)alpha {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && CDShouldSuppressNativeDepth()) {
        %orig(0.0);
        return;
    }
    %orig;
}

%new
- (void)cd_applyNativeDepthSuppression {
    if (CDShouldSuppressNativeDepth()) {
        CDApplyStockViewHidden(self, YES);
    } else {
        CDApplyStockViewHidden(self, NO);
    }
}

%end

%end

// ============================================================================
// Group 5: Lock Screen Notifications & "No older notifications" Hiding
// ============================================================================

static BOOL CDShouldHideNoNotifHint(void) {
    CDPrefs *p = [CDPrefs sharedPrefs];
    if (!p.enabled) return NO;
    return p.hideNoNotificationsText || (p.hideLockScreenNotifications && CDIsDeviceUILocked());
}

static BOOL CDShouldHideLockNotifList(void) {
    CDPrefs *p = [CDPrefs sharedPrefs];
    if (!p.enabled || !p.hideLockScreenNotifications) return NO;
    return CDIsDeviceUILocked();
}

%group LockScreenNotifications

%hook NCNotificationListSectionRevealHintView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gNotifHintViews addObject:self];
    [self cd_applyHintVisibility];
}

- (void)layoutSubviews {
    %orig;
    [self cd_applyHintVisibility];
}

- (void)setHidden:(BOOL)hidden {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && CDShouldHideNoNotifHint()) {
        %orig(YES);
        return;
    }
    %orig;
}

- (void)setAlpha:(CGFloat)alpha {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && CDShouldHideNoNotifHint()) {
        %orig(0.0);
        return;
    }
    %orig;
}

%new
- (void)cd_applyHintVisibility {
    CDApplyStockViewHidden(self, CDShouldHideNoNotifHint());
}

%end

%hook NCNotificationListView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gNotifListViews addObject:self];
    [self cd_applyNotificationVisibility];
}

- (void)layoutSubviews {
    %orig;
    [self cd_applyNotificationVisibility];
}

- (void)setHidden:(BOOL)hidden {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && CDShouldHideLockNotifList()) {
        %orig(YES);
        return;
    }
    %orig;
}

- (void)setAlpha:(CGFloat)alpha {
    if (!CDIsFlagSet(self, kCDApplyingStockHideKey) && CDShouldHideLockNotifList()) {
        %orig(0.0);
        return;
    }
    %orig;
}

%new
- (void)cd_applyNotificationVisibility {
    CDApplyStockViewHidden(self, CDShouldHideLockNotifList());
}

%end

%end

// ============================================================================
// Group 6: Pixel Material You Control Center Shade (iOS 15–17)
// ============================================================================

%group PixelControlCenter

%hook CCUIModularControlCenterOverlayViewController

- (void)viewDidLoad {
    %orig;
    CDInitRegistries();
    [gControlCenterVCs addObject:self];
    [self cd_applyPixelShade];
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    CDInitRegistries();
    [gControlCenterVCs addObject:self];
    [self cd_applyPixelShade];

    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled && prefs.pixelControlCenterEnabled) {
        CDPixelShadeView *shade = objc_getAssociatedObject(self, kCDPixelShadeKey);
        if (shade && !shade.hidden) {
            [shade playOpenAnimation];
        }
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled && prefs.pixelControlCenterEnabled) {
        CDPixelShadeView *shade = objc_getAssociatedObject(self, kCDPixelShadeKey);
        if (shade && !shade.hidden) {
            [shade playQuickCloseAnimation];
        }
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    CDPixelShadeView *shade = objc_getAssociatedObject(self, kCDPixelShadeKey);
    if (shade) {
        [shade resetAfterDismiss];
    }
}

- (void)viewDidLayoutSubviews {
    %orig;
    CDPixelShadeView *shade = objc_getAssociatedObject(self, kCDPixelShadeKey);
    if (shade && !shade.hidden) {
        if (!CGRectEqualToRect(shade.frame, self.view.bounds)) {
            shade.frame = self.view.bounds;
        }
        if (self.view.subviews.lastObject != shade) {
            [self.view bringSubviewToFront:shade];
        }
    }
}

%new
- (void)cd_applyPixelShade {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    BOOL active = prefs.enabled && prefs.pixelControlCenterEnabled;

    CDPixelShadeView *shade = objc_getAssociatedObject(self, kCDPixelShadeKey);
    if (active) {
        if (!shade) {
            shade = [[CDPixelShadeView alloc] initWithFrame:self.view.bounds];
            shade.onRequestDismiss = ^(BOOL systemAnimated) {
                Class ccc = NSClassFromString(@"SBControlCenterController");
                SEL sharedSel = NSSelectorFromString(@"sharedInstance");
                if (ccc && [ccc respondsToSelector:sharedSel]) {
                    @try {
                        typedef id (*SharedIMP)(id, SEL);
                        id inst = ((SharedIMP)objc_msgSend)(ccc, sharedSel);
                        SEL disSel = NSSelectorFromString(@"dismissAnimated:");
                        if (inst && [inst respondsToSelector:disSel]) {
                            typedef void (*DisIMP)(id, SEL, BOOL);
                            ((DisIMP)objc_msgSend)(inst, disSel, systemAnimated);
                        }
                    } @catch (NSException *ex) {}
                }
            };
            objc_setAssociatedObject(self, kCDPixelShadeKey, shade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [self.view addSubview:shade];
        } else if (shade.superview != self.view) {
            [self.view addSubview:shade];
        }

        for (UIView *sub in self.view.subviews) {
            if (sub != shade && !sub.hidden) {
                sub.hidden = YES;
            }
        }
        shade.hidden = NO;
        if (!CGRectEqualToRect(shade.frame, self.view.bounds)) {
            shade.frame = self.view.bounds;
        }
        [self.view bringSubviewToFront:shade];
        [shade refreshState];
    } else {
        if (shade) {
            shade.hidden = YES;
        }
        for (UIView *sub in self.view.subviews) {
            if (sub != shade && sub.hidden) {
                sub.hidden = NO;
            }
        }
    }
}

%end

%end

// ============================================================================
// Constructor
// ============================================================================

%ctor {
    @autoreleasepool {
        // Only run UI hooks inside SpringBoard (PosterBoard no longer needs stock clock hacks)
        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
        if (![bundleID isEqualToString:@"com.apple.springboard"]) {
            return;
        }

        CDInitRegistries();

        CDPrefs *prefs = [CDPrefs sharedPrefs];
        [prefs startObservingDarwinNotifications];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserverForName:kCDPrefsDidChangeLocalNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            BOOL forceScan = [note.userInfo[@"rescan"] boolValue];
            CDRefreshAll(forceScan);
        }];

        // Automatically rescan wallpaper whenever iOS changes the Lock Screen wallpaper
        NSArray<NSString *> *wallNotifs = @[
            @"SBFWallpaperDidChangeNotification",
            @"SBWallpaperDidChangeNotification",
            @"PBUIWallpaperDidChangeNotification"
        ];
        for (NSString *n in wallNotifs) {
            [nc addObserverForName:n object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    CDRefreshAll(YES);
                });
            }];
        }

        [nc addObserverForName:UIApplicationSignificantTimeChangeNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            CDUpdateAllClockTimes();
        }];

        if (objc_getClass("CSCoverSheetView") != nil) {
            %init(CoverSheetStage);
        }
        if (objc_getClass("CSProminentTimeView") != nil) {
            %init(HideStockClockIOS16);
        } else if (objc_getClass("SBFLockScreenDateView") != nil) {
            %init(HideStockClockIOS15);
        }
        if (objc_getClass("CSWallpaperFloatingLayerContainerView") != nil ||
            objc_getClass("PBUIPosterFloatingView") != nil) {
            %init(SuppressNativeDepth);
        }
        if (objc_getClass("NCNotificationListSectionRevealHintView") != nil ||
            objc_getClass("NCNotificationListView") != nil) {
            %init(LockScreenNotifications);
        }
        if (objc_getClass("CCUIModularControlCenterOverlayViewController") != nil) {
            %init(PixelControlCenter);
        }
    }
}
