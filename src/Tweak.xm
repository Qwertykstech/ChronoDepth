#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "CDPrefs.h"
#import "CDPrivateHeaders.h"

// ============================================================================
// Weak view registries for instant live reload without respring
// ============================================================================

static NSHashTable *gClockViews = nil;
static NSHashTable *gDisplayViews = nil;
static NSHashTable *gDepthViews = nil;
static NSHashTable *gLockViewControllers = nil;
static NSHashTable *gIOS15DateViews = nil;

static const void *kCDApplyingTransformKey = &kCDApplyingTransformKey;
static const void *kCDApplyingAlphaKey = &kCDApplyingAlphaKey;
static const void *kCDApplyingHiddenKey = &kCDApplyingHiddenKey;
static const void *kCDSystemAlphaKey = &kCDSystemAlphaKey;
static const void *kCDSystemTransformKey = &kCDSystemTransformKey;

static void CDApplyDepthLayerAppearance(UIView *view);

static void CDInitRegistries(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gClockViews = [NSHashTable weakObjectsHashTable];
        gDisplayViews = [NSHashTable weakObjectsHashTable];
        gDepthViews = [NSHashTable weakObjectsHashTable];
        gLockViewControllers = [NSHashTable weakObjectsHashTable];
        gIOS15DateViews = [NSHashTable weakObjectsHashTable];
    });
}

static BOOL CDIsFlagSet(id obj, const void *key) {
    NSNumber *n = objc_getAssociatedObject(obj, key);
    return [n boolValue];
}

static void CDSetFlag(id obj, const void *key, BOOL value) {
    objc_setAssociatedObject(obj, key, value ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static CGFloat CDGetStoredSystemAlpha(UIView *view) {
    NSNumber *n = objc_getAssociatedObject(view, kCDSystemAlphaKey);
    return n ? (CGFloat)[n doubleValue] : 1.0;
}

static void CDStoreSystemAlpha(UIView *view, CGFloat alpha) {
    objc_setAssociatedObject(view, kCDSystemAlphaKey, @(alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static CGAffineTransform CDGetStoredSystemTransform(UIView *view) {
    NSValue *v = objc_getAssociatedObject(view, kCDSystemTransformKey);
    return v ? [v CGAffineTransformValue] : CGAffineTransformIdentity;
}

static void CDStoreSystemTransform(UIView *view, CGAffineTransform t) {
    objc_setAssociatedObject(view, kCDSystemTransformKey, [NSValue valueWithCGAffineTransform:t], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static id CDSafeValueForKey(id obj, NSString *key) {
    if (!obj || !key) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (NSException *exception) {
        return nil;
    }
}

static void CDApplyShadowToView(UIView *view, CDPrefs *prefs) {
    if (!view) return;
    if (prefs.enabled && prefs.depthShadowEnabled) {
        view.layer.shadowColor = [UIColor blackColor].CGColor;
        view.layer.shadowOpacity = (float)prefs.shadowOpacity;
        view.layer.shadowRadius = prefs.shadowRadius;
        view.layer.shadowOffset = CGSizeMake(0.0, 4.0);
        view.layer.masksToBounds = NO;
    } else {
        view.layer.shadowOpacity = 0.0f;
        view.layer.shadowRadius = 0.0;
    }
}

static void CDDisableClippingChain(UIView *view, NSUInteger levels) {
    UIView *current = view;
    for (NSUInteger i = 0; i < levels && current != nil; i++) {
        current.clipsToBounds = NO;
        current.layer.masksToBounds = NO;
        current = current.superview;
    }
}

static void CDRefreshAllLiveViews(void) {
    CDInitRegistries();

    for (CSProminentTimeView *clockView in [gClockViews allObjects]) {
        if ([clockView respondsToSelector:@selector(cd_applyCustomStyle)]) {
            [clockView cd_applyCustomStyle];
        }
    }
    for (CSProminentDisplayView *displayView in [gDisplayViews allObjects]) {
        if ([displayView respondsToSelector:@selector(cd_applyWidgetAndLayerStyle)]) {
            [displayView cd_applyWidgetAndLayerStyle];
        }
    }
    for (UIView *depthView in [gDepthViews allObjects]) {
        if ([depthView respondsToSelector:@selector(cd_applyDepthLayerStyle)]) {
            [(CSWallpaperFloatingLayerContainerView *)depthView cd_applyDepthLayerStyle];
        } else {
            CDApplyDepthLayerAppearance(depthView);
        }
    }
    for (PBUIPosterLockViewController *vc in [gLockViewControllers allObjects]) {
        if ([vc respondsToSelector:@selector(cd_applyDepthStyle)]) {
            [vc cd_applyDepthStyle];
        }
    }
    for (SBFLockScreenDateView *dateView in [gIOS15DateViews allObjects]) {
        if ([dateView respondsToSelector:@selector(cd_applyCustomStyle)]) {
            [dateView cd_applyCustomStyle];
        }
    }
}

// ============================================================================
// Group 1: iOS 16–17 Lock Screen Clock Stretching & Widgets
// ============================================================================

%group iOS16Clock

%hook CSProminentTimeView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gClockViews addObject:self];
    [self cd_applyCustomStyle];
}

- (void)layoutSubviews {
    %orig;
    CDInitRegistries();
    [gClockViews addObject:self];
    [self cd_applyCustomStyle];
}

- (void)setFrame:(CGRect)frame {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled) {
        %orig;
        return;
    }
    // Reset transform around frame mutation to avoid UIKit undefined behavior
    CDSetFlag(self, kCDApplyingTransformKey, YES);
    [self setTransform:CGAffineTransformIdentity];
    CDSetFlag(self, kCDApplyingTransformKey, NO);

    %orig(frame);
    [self cd_applyCustomStyle];
}

- (void)setTransform:(CGAffineTransform)transform {
    if (CDIsFlagSet(self, kCDApplyingTransformKey)) {
        %orig;
        return;
    }
    CDStoreSystemTransform(self, transform);

    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled) {
        %orig;
        return;
    }
    CGAffineTransform custom = [prefs clockTransformForBounds:self.bounds];
    CGAffineTransform combined = CGAffineTransformConcat(custom, transform);
    %orig(combined);
}

- (void)setAlpha:(CGFloat)alpha {
    if (CDIsFlagSet(self, kCDApplyingAlphaKey)) {
        %orig;
        return;
    }
    CDStoreSystemAlpha(self, alpha);

    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled) {
        %orig;
        return;
    }
    %orig(alpha * prefs.clockOpacity);
}

%new
- (void)cd_applyCustomStyle {
    CDPrefs *prefs = [CDPrefs sharedPrefs];

    if (prefs.enabled) {
        CDDisableClippingChain(self, 3);
        if ([self respondsToSelector:@selector(textLabel)] && self.textLabel) {
            self.textLabel.clipsToBounds = NO;
            self.textLabel.layer.masksToBounds = NO;
        }
    }

    CGAffineTransform sysTransform = CDGetStoredSystemTransform(self);
    CGAffineTransform targetTransform = prefs.enabled
        ? CGAffineTransformConcat([prefs clockTransformForBounds:self.bounds], sysTransform)
        : sysTransform;

    CDSetFlag(self, kCDApplyingTransformKey, YES);
    self.transform = targetTransform;
    CDSetFlag(self, kCDApplyingTransformKey, NO);

    CGFloat sysAlpha = CDGetStoredSystemAlpha(self);
    CGFloat targetAlpha = prefs.enabled ? (sysAlpha * prefs.clockOpacity) : sysAlpha;

    CDSetFlag(self, kCDApplyingAlphaKey, YES);
    self.alpha = targetAlpha;
    CDSetFlag(self, kCDApplyingAlphaKey, NO);

    CDApplyShadowToView(self, prefs);
}

%end

%hook CSProminentDisplayView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gDisplayViews addObject:self];
    [self cd_applyWidgetAndLayerStyle];
}

- (void)layoutSubviews {
    %orig;
    CDInitRegistries();
    [gDisplayViews addObject:self];
    [self cd_applyWidgetAndLayerStyle];
}

%new
- (void)cd_applyWidgetAndLayerStyle {
    CDPrefs *prefs = [CDPrefs sharedPrefs];

    if (prefs.enabled) {
        self.clipsToBounds = NO;
        self.layer.masksToBounds = NO;
    }

    // Shift widget row cleanly below stretched clock
    UIView *widgetRow = nil;
    if ([self respondsToSelector:@selector(complicationRowView)]) {
        widgetRow = self.complicationRowView;
    }
    if (!widgetRow) {
        widgetRow = CDSafeValueForKey(self, @"_complicationRowView");
    }

    if ([widgetRow isKindOfClass:[UIView class]]) {
        UIView *timeView = [self respondsToSelector:@selector(timeView)] ? self.timeView : CDSafeValueForKey(self, @"_timeView");
        CGFloat clockHeight = [timeView isKindOfClass:[UIView class]] ? CGRectGetHeight(timeView.bounds) : 100.0;
        CGFloat widgetDy = [prefs effectiveWidgetOffsetYForClockHeight:clockHeight];

        if (prefs.enabled && fabs(widgetDy) > 0.1) {
            widgetRow.transform = CGAffineTransformMakeTranslation(0.0, widgetDy);
        } else {
            widgetRow.transform = CGAffineTransformIdentity;
        }
    }

    // Apply Z-layer priority relative to Depth Effect floating cutout
    if (!prefs.enabled || prefs.layerPriority == CDLayerPriorityAuto) {
        self.layer.zPosition = 0.0;
    } else if (prefs.layerPriority == CDLayerPriorityClockAboveSubject) {
        self.layer.zPosition = 500.0;
    } else if (prefs.layerPriority == CDLayerPrioritySubjectAboveClock) {
        self.layer.zPosition = 0.0;
    }
}

%end

%end

// ============================================================================
// Group 2: iOS 15 Lock Screen Clock Stretching
// ============================================================================

%group iOS15Clock

%hook SBFLockScreenDateView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gIOS15DateViews addObject:self];
    [self cd_applyCustomStyle];
}

- (void)layoutSubviews {
    %orig;
    CDInitRegistries();
    [gIOS15DateViews addObject:self];
    [self cd_applyCustomStyle];
}

- (void)_updateLabels {
    %orig;
    [self cd_applyCustomStyle];
}

%new
- (void)cd_applyCustomStyle {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    UIView *timeLabel = CDSafeValueForKey(self, @"_timeLabel");
    if (![timeLabel isKindOfClass:[UIView class]]) return;

    if (prefs.enabled) {
        CDDisableClippingChain(timeLabel, 3);
        timeLabel.transform = [prefs clockTransformForBounds:timeLabel.bounds];
        timeLabel.alpha = prefs.clockOpacity;
    } else {
        timeLabel.transform = CGAffineTransformIdentity;
        timeLabel.alpha = 1.0;
    }
    CDApplyShadowToView(timeLabel, prefs);

    // Optional date/subtitle push so elongated clocks don't collide on iOS 15
    UIView *subtitleView = CDSafeValueForKey(self, @"_dateSubtitleView");
    if ([subtitleView isKindOfClass:[UIView class]]) {
        CGFloat clockHeight = CGRectGetHeight(timeLabel.bounds);
        CGFloat dy = [prefs effectiveWidgetOffsetYForClockHeight:clockHeight];
        if (prefs.enabled && fabs(dy) > 0.1) {
            subtitleView.transform = CGAffineTransformMakeTranslation(0.0, dy);
        } else {
            subtitleView.transform = CGAffineTransformIdentity;
        }
    }
}

%end

%end

// ============================================================================
// Group 3: iOS 16–17 Depth Effect Foreground Layer (CoverSheet)
// ============================================================================

static void CDApplyDepthLayerAppearance(UIView *view) {
    if (!view) return;
    CDPrefs *prefs = [CDPrefs sharedPrefs];

    CGFloat sysAlpha = CDGetStoredSystemAlpha(view);
    CGFloat targetAlpha = sysAlpha;
    BOOL forceHide = NO;
    BOOL forceShow = NO;

    if (prefs.enabled) {
        if (prefs.depthMode == CDDepthModeForceDisable) {
            targetAlpha = 0.0;
            forceHide = YES;
        } else {
            targetAlpha = sysAlpha * prefs.depthOpacity;
            if (prefs.depthMode == CDDepthModeForceEnable || prefs.bypassDepthLimits) {
                forceShow = YES;
            }
        }
    }

    CDSetFlag(view, kCDApplyingAlphaKey, YES);
    view.alpha = targetAlpha;
    CDSetFlag(view, kCDApplyingAlphaKey, NO);

    if (forceHide || forceShow) {
        CDSetFlag(view, kCDApplyingHiddenKey, YES);
        view.hidden = forceHide ? YES : NO;
        CDSetFlag(view, kCDApplyingHiddenKey, NO);
    }

    // Z-position layer priority
    if (!prefs.enabled || prefs.layerPriority == CDLayerPriorityAuto) {
        view.layer.zPosition = 0.0;
    } else if (prefs.layerPriority == CDLayerPrioritySubjectAboveClock) {
        view.layer.zPosition = 500.0;
    } else if (prefs.layerPriority == CDLayerPriorityClockAboveSubject) {
        view.layer.zPosition = -100.0;
    }
}

%group DepthEffectCoverSheet

%hook CSWallpaperFloatingLayerContainerView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gDepthViews addObject:self];
    [self cd_applyDepthLayerStyle];
}

- (void)layoutSubviews {
    %orig;
    CDInitRegistries();
    [gDepthViews addObject:self];
    [self cd_applyDepthLayerStyle];
}

- (void)setAlpha:(CGFloat)alpha {
    if (CDIsFlagSet(self, kCDApplyingAlphaKey)) {
        %orig;
        return;
    }
    CDStoreSystemAlpha(self, alpha);

    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled) {
        %orig;
        return;
    }
    if (prefs.depthMode == CDDepthModeForceDisable) {
        %orig(0.0);
        return;
    }
    %orig(alpha * prefs.depthOpacity);
}

- (void)setHidden:(BOOL)hidden {
    if (CDIsFlagSet(self, kCDApplyingHiddenKey)) {
        %orig;
        return;
    }
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled) {
        if (prefs.depthMode == CDDepthModeForceDisable) {
            %orig(YES);
            return;
        }
        if (prefs.depthMode == CDDepthModeForceEnable || prefs.bypassDepthLimits) {
            %orig(NO);
            return;
        }
    }
    %orig;
}

%new
- (void)cd_applyDepthLayerStyle {
    CDApplyDepthLayerAppearance(self);
}

%end

%end

// ============================================================================
// Group 4: iOS 16–17 Depth Effect Foreground Layer (PaperBoardUI)
// ============================================================================

%group DepthEffectPaperBoard

%hook PBUIPosterFloatingView

- (void)didMoveToWindow {
    %orig;
    CDInitRegistries();
    [gDepthViews addObject:self];
    [self cd_applyDepthLayerStyle];
}

- (void)layoutSubviews {
    %orig;
    CDInitRegistries();
    [gDepthViews addObject:self];
    [self cd_applyDepthLayerStyle];
}

- (void)setAlpha:(CGFloat)alpha {
    if (CDIsFlagSet(self, kCDApplyingAlphaKey)) {
        %orig;
        return;
    }
    CDStoreSystemAlpha(self, alpha);

    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled) {
        %orig;
        return;
    }
    if (prefs.depthMode == CDDepthModeForceDisable) {
        %orig(0.0);
        return;
    }
    %orig(alpha * prefs.depthOpacity);
}

- (void)setHidden:(BOOL)hidden {
    if (CDIsFlagSet(self, kCDApplyingHiddenKey)) {
        %orig;
        return;
    }
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled) {
        if (prefs.depthMode == CDDepthModeForceDisable) {
            %orig(YES);
            return;
        }
        if (prefs.depthMode == CDDepthModeForceEnable || prefs.bypassDepthLimits) {
            %orig(NO);
            return;
        }
    }
    %orig;
}

%new
- (void)cd_applyDepthLayerStyle {
    CDApplyDepthLayerAppearance(self);
}

%end

%hook PBUIPosterLockViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    CDInitRegistries();
    [gLockViewControllers addObject:self];
    [self cd_applyDepthStyle];
}

- (void)setFloatingLayerHidden:(BOOL)hidden {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled) {
        if (prefs.depthMode == CDDepthModeForceDisable) {
            %orig(YES);
            return;
        }
        if (prefs.depthMode == CDDepthModeForceEnable || prefs.bypassDepthLimits) {
            %orig(NO);
            return;
        }
    }
    %orig;
}

%new
- (void)cd_applyDepthStyle {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled && [self respondsToSelector:@selector(setFloatingLayerHidden:)]) {
        if (prefs.depthMode == CDDepthModeForceDisable) {
            [self setFloatingLayerHidden:YES];
        } else if (prefs.depthMode == CDDepthModeForceEnable || prefs.bypassDepthLimits) {
            [self setFloatingLayerHidden:NO];
        }
    }

    UIView *floatingView = nil;
    if ([self respondsToSelector:@selector(floatingView)]) {
        floatingView = [self floatingView];
    }
    if (!floatingView) {
        floatingView = CDSafeValueForKey(self, @"_floatingView");
    }
    if ([floatingView isKindOfClass:[UIView class]]) {
        [gDepthViews addObject:floatingView];
        CDApplyDepthLayerAppearance(floatingView);
    }
}

%end

%end

// ============================================================================
// Group 5: PosterKit / PosterBoard Depth Eligibility & Bypass Limits
// ============================================================================

%group DepthEffectPosterKit

%hook PRPosterRenderingConfiguration

- (BOOL)isDepthEffectDisabled {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled) {
        if (prefs.depthMode == CDDepthModeForceEnable) {
            return NO;
        }
        if (prefs.depthMode == CDDepthModeForceDisable) {
            return YES;
        }
    }
    return %orig;
}

%end

%hook PRMutablePosterRenderingConfiguration

- (void)setDepthEffectDisabled:(BOOL)disabled {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled) {
        if (prefs.depthMode == CDDepthModeForceEnable) {
            %orig(NO);
            return;
        }
        if (prefs.depthMode == CDDepthModeForceDisable) {
            %orig(YES);
            return;
        }
    }
    %orig;
}

%end

%hook PRPosterEnvironmentImpl

- (BOOL)isDepthEffectDisabled {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled) {
        if (prefs.depthMode == CDDepthModeForceDisable) {
            return YES;
        }
        if (prefs.depthMode == CDDepthModeForceEnable || prefs.bypassDepthLimits) {
            return NO;
        }
    }
    return %orig;
}

- (BOOL)isDepthEffectDisallowed {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled) {
        if (prefs.depthMode == CDDepthModeForceDisable) {
            return YES;
        }
        if (prefs.depthMode == CDDepthModeForceEnable || prefs.bypassDepthLimits) {
            return NO;
        }
    }
    return %orig;
}

%end

%end

// ============================================================================
// Constructor
// ============================================================================

%ctor {
    @autoreleasepool {
        CDInitRegistries();

        CDPrefs *prefs = [CDPrefs sharedPrefs];
        [prefs startObservingDarwinNotifications];

        [[NSNotificationCenter defaultCenter] addObserverForName:kCDPrefsDidChangeLocalNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            CDRefreshAllLiveViews();
        }];

        // Clock hooks: iOS 16–17 vs iOS 15
        if (objc_getClass("CSProminentTimeView") != nil) {
            %init(iOS16Clock);
        } else if (objc_getClass("SBFLockScreenDateView") != nil) {
            %init(iOS15Clock);
        }

        // Depth effect hooks (iOS 16–17)
        if (objc_getClass("CSWallpaperFloatingLayerContainerView") != nil) {
            %init(DepthEffectCoverSheet);
        }
        if (objc_getClass("PBUIPosterFloatingView") != nil || objc_getClass("PBUIPosterLockViewController") != nil) {
            %init(DepthEffectPaperBoard);
        }
        if (objc_getClass("PRPosterRenderingConfiguration") != nil || objc_getClass("PRPosterEnvironmentImpl") != nil) {
            %init(DepthEffectPosterKit);
        }
    }
}
