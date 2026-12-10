#import "CDRootListController.h"
#import "CDPrefs.h"
#import "CDWallpaperAnalyzer.h"
#import "CDCustomClockView.h"
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <spawn.h>
#import <unistd.h>
#import <math.h>

#if __has_include(<rootless.h>)
#import <rootless.h>
#else
#define ROOT_PATH(path) path
#define ROOT_PATH_NS(path) path
#endif

extern char **environ;

// ============================================================================
// Synthetic Pixel Mountain Peak Preview Artwork (matches Pixel Studio aesthetic
// when no custom photo is loaded, complete with real depth cutout & contour!)
// ============================================================================

static void CDCreateSyntheticPreviewAssets(CGSize size,
                                           UIImage **outBgImage,
                                           CDWallpaperAnalysisResult **outAnalysis) {
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = UIScreen.mainScreen.scale;

    // 1. Dark starry night sky + glowing pink-coral mountain peak background
    fmt.opaque = YES;
    UIGraphicsImageRenderer *bgRenderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    UIImage *bgImg = [bgRenderer imageWithActions:^(UIGraphicsImageRendererContext *rctx) {
        CGContextRef ctx = rctx.CGContext;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        NSArray *skyColors = @[
            (__bridge id)[UIColor colorWithRed:0.06 green:0.08 blue:0.16 alpha:1.0].CGColor,
            (__bridge id)[UIColor colorWithRed:0.12 green:0.15 blue:0.27 alpha:1.0].CGColor,
            (__bridge id)[UIColor colorWithRed:0.19 green:0.17 blue:0.30 alpha:1.0].CGColor
        ];
        CGGradientRef skyGrad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)skyColors, NULL);
        CGContextDrawLinearGradient(ctx, skyGrad, CGPointZero, CGPointMake(0, size.height), 0);
        CGGradientRelease(skyGrad);

        // Subtle horizon glow behind peak
        NSArray *glowColors = @[
            (__bridge id)[UIColor colorWithRed:0.98 green:0.42 blue:0.52 alpha:0.36].CGColor,
            (__bridge id)[UIColor colorWithRed:0.98 green:0.42 blue:0.52 alpha:0.0].CGColor
        ];
        CGGradientRef glow = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)glowColors, NULL);
        CGPoint peakCenter = CGPointMake(size.width * 0.52, size.height * 0.50);
        CGContextDrawRadialGradient(ctx, glow, peakCenter, 0, peakCenter, size.width * 0.72, 0);
        CGGradientRelease(glow);

        // Mountain silhouette path
        UIBezierPath *mtn = [UIBezierPath bezierPath];
        [mtn moveToPoint:CGPointMake(0, size.height)];
        [mtn addLineToPoint:CGPointMake(0, size.height * 0.66)];
        [mtn addCurveToPoint:CGPointMake(size.width * 0.52, size.height * 0.41)
               controlPoint1:CGPointMake(size.width * 0.22, size.height * 0.56)
               controlPoint2:CGPointMake(size.width * 0.36, size.height * 0.44)];
        [mtn addCurveToPoint:CGPointMake(size.width, size.height * 0.64)
               controlPoint1:CGPointMake(size.width * 0.68, size.height * 0.45)
               controlPoint2:CGPointMake(size.width * 0.84, size.height * 0.58)];
        [mtn addLineToPoint:CGPointMake(size.width, size.height)];
        [mtn closePath];

        CGContextSaveGState(ctx);
        [mtn addClip];
        NSArray *mtnColors = @[
            (__bridge id)[UIColor colorWithRed:0.96 green:0.36 blue:0.46 alpha:1.0].CGColor,
            (__bridge id)[UIColor colorWithRed:0.38 green:0.20 blue:0.36 alpha:1.0].CGColor,
            (__bridge id)[UIColor colorWithRed:0.08 green:0.10 blue:0.18 alpha:1.0].CGColor
        ];
        CGGradientRef mtnGrad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)mtnColors, NULL);
        CGContextDrawLinearGradient(ctx, mtnGrad,
                                    CGPointMake(size.width * 0.52, size.height * 0.40),
                                    CGPointMake(size.width * 0.52, size.height * 0.96), 0);
        CGGradientRelease(mtnGrad);
        CGContextRestoreGState(ctx);
        CGColorSpaceRelease(cs);
    }];

    // 2. Transparent mountain foreground cutout for LIVE Depth Effect preview!
    fmt.opaque = NO;
    UIGraphicsImageRenderer *cutRenderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    UIImage *cutoutImg = [cutRenderer imageWithActions:^(UIGraphicsImageRendererContext *rctx) {
        UIBezierPath *mtn = [UIBezierPath bezierPath];
        [mtn moveToPoint:CGPointMake(0, size.height)];
        [mtn addLineToPoint:CGPointMake(0, size.height * 0.66)];
        [mtn addCurveToPoint:CGPointMake(size.width * 0.52, size.height * 0.41)
               controlPoint1:CGPointMake(size.width * 0.22, size.height * 0.56)
               controlPoint2:CGPointMake(size.width * 0.36, size.height * 0.44)];
        [mtn addCurveToPoint:CGPointMake(size.width, size.height * 0.64)
               controlPoint1:CGPointMake(size.width * 0.68, size.height * 0.45)
               controlPoint2:CGPointMake(size.width * 0.84, size.height * 0.58)];
        [mtn addLineToPoint:CGPointMake(size.width, size.height)];
        [mtn closePath];

        [mtn addClip];
        [bgImg drawInRect:CGRectMake(0, 0, size.width, size.height)];
    }];

    // 3. Exact 128-point mountain contour profile matching the curve above
    NSMutableArray<NSNumber *> *contour = [NSMutableArray arrayWithCapacity:128];
    for (int i = 0; i < 128; i++) {
        double x = (double)i / 127.0;
        double d = fabs(x - 0.52) / 0.52;
        double y = 0.41 + 0.26 * pow(d, 1.35);
        [contour addObject:@(y)];
    }

    CDWallpaperAnalysisResult *res = [[CDWallpaperAnalysisResult alloc] init];
    res.foregroundCutoutImage = cutoutImg;
    res.contourTopY = contour;
    res.adaptiveAccentColor = [UIColor colorWithRed:0.99 green:0.72 blue:0.78 alpha:1.0];
    res.hasValidSubject = YES;
    res.subjectTopMinY = 0.41;
    res.subjectCenterX = 0.52;
    res.openBackgroundBottomY = 0.41;
    res.bestBackgroundRect = CGRectMake(0.08, 0.08, 0.84, 0.33);

    if (outBgImage) *outBgImage = bgImg;
    if (outAnalysis) *outAnalysis = res;
}

// ============================================================================
// Thick Material You / Pixel Pill Slider Control
// ============================================================================

@interface CDMaterialSliderRow : UIView
@property (nonatomic, copy) NSString *prefKey;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, copy) NSString *suffix;
@property (nonatomic, assign) NSInteger decimals;
@property (nonatomic, assign) BOOL asPercent;
@property (nonatomic, copy) void (^onValueChanged)(float value, BOOL finished);
- (void)setSliderValue:(float)val;
@end

@implementation CDMaterialSliderRow

- (instancetype)initWithTitle:(NSString *)title
                      prefKey:(NSString *)prefKey
                          min:(float)minVal
                          max:(float)maxVal
                       suffix:(NSString *)suffix
                     decimals:(NSInteger)decimals
                    asPercent:(BOOL)asPercent {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _prefKey = [prefKey copy];
        _suffix = [suffix copy] ?: @"";
        _decimals = decimals;
        _asPercent = asPercent;
        self.translatesAutoresizingMaskIntoConstraints = NO;

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.text = title;
        _titleLabel.textColor = [UIColor colorWithWhite:0.93 alpha:1.0];
        _titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_titleLabel];

        _valueLabel = [[UILabel alloc] init];
        _valueLabel.textColor = [UIColor colorWithRed:0.66 green:0.78 blue:1.0 alpha:1.0];
        _valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightSemibold];
        _valueLabel.textAlignment = NSTextAlignmentRight;
        _valueLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_valueLabel];

        UIView *pillTrack = [[UIView alloc] init];
        pillTrack.backgroundColor = [UIColor colorWithWhite:0.22 alpha:1.0];
        pillTrack.layer.cornerRadius = 15.0;
        pillTrack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:pillTrack];

        _slider = [[UISlider alloc] init];
        _slider.minimumValue = minVal;
        _slider.maximumValue = maxVal;
        _slider.minimumTrackTintColor = [UIColor colorWithRed:0.74 green:0.84 blue:1.0 alpha:1.0];
        _slider.maximumTrackTintColor = [UIColor clearColor];
        _slider.thumbTintColor = [UIColor whiteColor];
        _slider.translatesAutoresizingMaskIntoConstraints = NO;
        [_slider addTarget:self action:@selector(_changed:) forControlEvents:UIControlEventValueChanged];
        [_slider addTarget:self action:@selector(_ended:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        [pillTrack addSubview:_slider];

        [NSLayoutConstraint activateConstraints:@[
            [_titleLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:2.0],
            [_titleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_valueLabel.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor],
            [_valueLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [_valueLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_titleLabel.trailingAnchor constant:8.0],

            [pillTrack.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:8.0],
            [pillTrack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [pillTrack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [pillTrack.heightAnchor constraintEqualToConstant:30.0],
            [pillTrack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-4.0],

            [_slider.leadingAnchor constraintEqualToAnchor:pillTrack.leadingAnchor constant:10.0],
            [_slider.trailingAnchor constraintEqualToAnchor:pillTrack.trailingAnchor constant:-10.0],
            [_slider.centerYAnchor constraintEqualToAnchor:pillTrack.centerYAnchor]
        ]];
    }
    return self;
}

- (void)setSliderValue:(float)val {
    self.slider.value = val;
    [self _updateText:val];
}

- (void)_updateText:(float)val {
    float disp = self.asPercent ? (val * 100.0f) : val;
    if (self.decimals <= 0) {
        self.valueLabel.text = [NSString stringWithFormat:@"%.0f%@", disp, self.suffix];
    } else if (self.decimals == 1) {
        self.valueLabel.text = [NSString stringWithFormat:@"%.1f%@", disp, self.suffix];
    } else {
        self.valueLabel.text = [NSString stringWithFormat:@"%.2f%@", disp, self.suffix];
    }
}

- (void)_changed:(UISlider *)s {
    [self _updateText:s.value];
    if (self.onValueChanged) self.onValueChanged(s.value, NO);
}

- (void)_ended:(UISlider *)s {
    [self _updateText:s.value];
    if (self.onValueChanged) self.onValueChanged(s.value, YES);
}

@end

// ============================================================================
// Live Lock Screen Phone Mockup Card (for the Horizontal Style Carousel)
// ============================================================================

@interface CDPhonePreviewCard : UIView
@property (nonatomic, strong) UIImageView *wallpaperView;
@property (nonatomic, strong) CDCustomClockView *clockView;
@property (nonatomic, strong) UIImageView *depthCutoutView;
@property (nonatomic, assign) CDClockStyle styleIndex;
@end

@implementation CDPhonePreviewCard

- (instancetype)initWithStyle:(CDClockStyle)style frame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _styleIndex = style;
        self.backgroundColor = [UIColor colorWithRed:0.08 green:0.09 blue:0.13 alpha:1.0];
        self.layer.cornerRadius = 24.0;
        self.layer.masksToBounds = YES;
        self.layer.borderWidth = 2.5;
        self.layer.borderColor = [UIColor colorWithWhite:0.25 alpha:1.0].CGColor;

        _wallpaperView = [[UIImageView alloc] initWithFrame:self.bounds];
        _wallpaperView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _wallpaperView.contentMode = UIViewContentModeScaleAspectFill;
        _wallpaperView.clipsToBounds = YES;
        [self addSubview:_wallpaperView];

        _clockView = [[CDCustomClockView alloc] initWithFrame:self.bounds];
        _clockView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _clockView.overrideClockStyle = (NSInteger)style;
        _clockView.previewMode = YES;
        [self addSubview:_clockView];

        _depthCutoutView = [[UIImageView alloc] initWithFrame:self.bounds];
        _depthCutoutView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _depthCutoutView.contentMode = UIViewContentModeScaleAspectFill;
        _depthCutoutView.clipsToBounds = YES;
        [self addSubview:_depthCutoutView];

        // Subtle Lock Screen quick-action circles & home bar at bottom of mockup (just like the reference screenshot!)
        UIView *lockDot = [[UIView alloc] init];
        lockDot.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
        lockDot.layer.cornerRadius = 11.0;
        lockDot.layer.borderWidth = 1.0;
        lockDot.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.22].CGColor;
        lockDot.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:lockDot];

        UIView *homeBar = [[UIView alloc] init];
        homeBar.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.65];
        homeBar.layer.cornerRadius = 1.5;
        homeBar.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:homeBar];

        [NSLayoutConstraint activateConstraints:@[
            [lockDot.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [lockDot.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-36.0],
            [lockDot.widthAnchor constraintEqualToConstant:22.0],
            [lockDot.heightAnchor constraintEqualToConstant:22.0],

            [homeBar.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [homeBar.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-7.0],
            [homeBar.widthAnchor constraintEqualToConstant:52.0],
            [homeBar.heightAnchor constraintEqualToConstant:3.0]
        ]];
    }
    return self;
}

- (void)applyWallpaper:(UIImage *)bgImg analysis:(CDWallpaperAnalysisResult *)res prefs:(CDPrefs *)prefs selected:(BOOL)selected {
    self.wallpaperView.image = bgImg;
    self.clockView.analysisResult = res;
    [self.clockView reloadConfiguration];

    BOOL showDepth = prefs.universalDepthEnabled && res.hasValidSubject && res.foregroundCutoutImage != nil;
    self.depthCutoutView.hidden = !showDepth;
    self.depthCutoutView.image = showDepth ? res.foregroundCutoutImage : nil;
    self.depthCutoutView.alpha = showDepth ? prefs.depthOpacity : 0.0;

    if (prefs.layerPriority == CDLayerPriorityClockAboveSubject) {
        [self insertSubview:self.depthCutoutView belowSubview:self.clockView];
    } else {
        [self insertSubview:self.depthCutoutView aboveSubview:self.clockView];
    }

    self.layer.borderColor = selected
        ? [UIColor colorWithRed:0.74 green:0.84 blue:1.0 alpha:0.95].CGColor
        : [UIColor colorWithWhite:0.22 alpha:1.0].CGColor;
    self.alpha = selected ? 1.0 : 0.55;
    self.transform = selected ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.88, 0.88);
}

@end

// ============================================================================
// Main Pixel-Style Dark Studio Controller
// ============================================================================

@interface CDRootListController ()
@property (nonatomic, strong) UIScrollView *mainScrollView;
@property (nonatomic, strong) UIScrollView *carouselScrollView;
@property (nonatomic, strong) NSArray<CDPhonePreviewCard *> *previewCards;
@property (nonatomic, strong) UILabel *styleNameLabel;
@property (nonatomic, strong) UIPageControl *stylePageControl;
@property (nonatomic, strong) UISwitch *masterSwitch;

@property (nonatomic, strong) NSArray<UIButton *> *tabButtons;
@property (nonatomic, strong) NSArray<UIView *> *tabPanels;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *tabBottomConstraints;
@property (nonatomic, assign) NSInteger activeTabIndex;

@property (nonatomic, strong) NSArray<UIButton *> *colorSwatchButtons;
@property (nonatomic, strong) UISegmentedControl *materialControl;
@property (nonatomic, strong) UISegmentedControl *timeFormatControl;
@property (nonatomic, strong) UISegmentedControl *layerPriorityControl;
@property (nonatomic, strong) UISwitch *showDateSwitch;
@property (nonatomic, strong) UISwitch *depthEnabledSwitch;
@property (nonatomic, strong) UISwitch *customPhotoSwitch;
@property (nonatomic, strong) UISwitch *contourEnabledSwitch;
@property (nonatomic, strong) UISwitch *hideLockNotifsSwitch;
@property (nonatomic, strong) UISwitch *hideNoNotifHintSwitch;
@property (nonatomic, strong) UISwitch *pixelShadeSwitch;
@property (nonatomic, strong) UISwitch *shadeQuickRowSwitch;
@property (nonatomic, strong) UISwitch *pixelPasscodeSwitch;
@property (nonatomic, strong) UISwitch *duoTiltSwitch;
@property (nonatomic, strong) UISwitch *duoUnfoldWakeSwitch;
@property (nonatomic, strong) UISegmentedControl *duoHingeControl;
@property (nonatomic, strong) UISegmentedControl *shadeBackdropControl;
@property (nonatomic, strong) NSArray<UIButton *> *shadeThemeButtons;

@property (nonatomic, strong) NSMutableDictionary<NSString *, CDMaterialSliderRow *> *sliders;

@property (nonatomic, strong) UIImage *previewBgImage;
@property (nonatomic, strong) CDWallpaperAnalysisResult *previewAnalysis;
@property (nonatomic, assign) BOOL carouselDidInitialScroll;
@end

@implementation CDRootListController

- (NSBundle *)cd_bundle {
    return [NSBundle bundleForClass:[self class]];
}

- (NSString *)cd_loc:(NSString *)key fallback:(NSString *)fallback {
    NSString *v = [[self cd_bundle] localizedStringForKey:key value:fallback table:@"Root"];
    return v.length > 0 ? v : fallback;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"ChronoDepth";
    self.view.backgroundColor = [UIColor colorWithRed:0.08 green:0.085 blue:0.10 alpha:1.0];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.sliders = [NSMutableDictionary dictionary];

    UIBarButtonItem *respringBtn = [[UIBarButtonItem alloc] initWithTitle:@"Respring"
                                                                    style:UIBarButtonItemStylePlain
                                                                   target:self
                                                                   action:@selector(cd_respringTapped)];
    self.navigationItem.rightBarButtonItem = respringBtn;

    [[CDPrefs sharedPrefs] reload];
    [self _loadPreviewAssetsForceRescan:NO];
    [self _buildStudioUI];
    [self _syncControlsFromPrefs];
    [self _refreshPreviewCards];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self _layoutCarouselCards];
    if (!self.carouselDidInitialScroll && CGRectGetWidth(self.carouselScrollView.bounds) > 50.0) {
        self.carouselDidInitialScroll = YES;
        [self _scrollCarouselToStyle:[CDPrefs sharedPrefs].clockStyle animated:NO];
    }
}

#pragma mark - Preferences Helpers

- (void)_setPrefValue:(id)val forKey:(NSString *)key notifyRescan:(BOOL)rescan {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)val,
                             (__bridge CFStringRef)kCDPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kCDPrefsDomain);
    [[CDPrefs sharedPrefs] reload];

    NSString *notif = rescan ? kCDPrefsRescanWallpaperNotification : kCDPrefsReloadNotification;
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)notif,
                                         NULL, NULL, YES);

    if (rescan) {
        [self _loadPreviewAssetsForceRescan:YES];
    }
    [self _refreshPreviewCards];
}

- (void)_loadPreviewAssetsForceRescan:(BOOL)forceRescan {
    CGSize previewSize = CGSizeMake(180.0, 340.0);
    UIImage *synthBg = nil;
    CDWallpaperAnalysisResult *synthRes = nil;
    CDCreateSyntheticPreviewAssets(previewSize, &synthBg, &synthRes);

    // Default immediately to gorgeous Pixel mountain artwork so preview is never blank
    if (!self.previewBgImage) {
        self.previewBgImage = synthBg;
        self.previewAnalysis = synthRes;
    }

    // If user selected a custom wallpaper photo, display & analyze it live in the preview!
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (prefs.useCustomWallpaperImage && [fm fileExistsAtPath:kCDCustomWallpaperPath]) {
        UIImage *userPhoto = [UIImage imageWithContentsOfFile:kCDCustomWallpaperPath];
        if (userPhoto) {
            self.previewBgImage = userPhoto;
            __weak typeof(self) weakSelf = self;
            [[CDWallpaperAnalyzer sharedAnalyzer] analyzeCurrentWallpaperForce:forceRescan completion:^(CDWallpaperAnalysisResult *result) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf && result) {
                    strongSelf.previewAnalysis = result;
                    [strongSelf _refreshPreviewCards];
                }
            }];
            return;
        }
    }

    self.previewBgImage = synthBg;
    self.previewAnalysis = synthRes;
}

#pragma mark - Studio UI Construction (Pixel Wallpaper & Style Aesthetic)

- (void)_buildStudioUI {
    self.mainScrollView = [[UIScrollView alloc] init];
    self.mainScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.mainScrollView.alwaysBounceVertical = YES;
    self.mainScrollView.showsVerticalScrollIndicator = NO;
    [self.view addSubview:self.mainScrollView];

    UIView *content = [[UIView alloc] init];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [self.mainScrollView addSubview:content];

    [NSLayoutConstraint activateConstraints:@[
        [self.mainScrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.mainScrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.mainScrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.mainScrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [content.topAnchor constraintEqualToAnchor:self.mainScrollView.topAnchor],
        [content.leadingAnchor constraintEqualToAnchor:self.mainScrollView.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:self.mainScrollView.trailingAnchor],
        [content.bottomAnchor constraintEqualToAnchor:self.mainScrollView.bottomAnchor],
        [content.widthAnchor constraintEqualToAnchor:self.mainScrollView.widthAnchor]
    ]];

    // 1. Top Compact Brand Bar (ChromoDepth RGB Emblem + Enable toggle)
    UIView *topBar = [[UIView alloc] init];
    topBar.backgroundColor = [UIColor colorWithRed:0.13 green:0.14 blue:0.17 alpha:1.0];
    topBar.layer.cornerRadius = 18.0;
    topBar.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:topBar];

    UIImage *emblemImg = [UIImage imageNamed:@"emblem" inBundle:[self cd_bundle] compatibleWithTraitCollection:nil];
    UIImageView *emblemIv = [[UIImageView alloc] initWithImage:emblemImg];
    emblemIv.contentMode = UIViewContentModeScaleAspectFit;
    emblemIv.translatesAutoresizingMaskIntoConstraints = NO;
    [topBar addSubview:emblemIv];

    UILabel *enableTitle = [[UILabel alloc] init];
    enableTitle.text = [self cd_loc:@"ENABLE_TWEAK" fallback:@"ChronoDepth"];
    enableTitle.textColor = [UIColor whiteColor];
    enableTitle.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
    enableTitle.translatesAutoresizingMaskIntoConstraints = NO;
    [topBar addSubview:enableTitle];

    self.masterSwitch = [[UISwitch alloc] init];
    self.masterSwitch.onTintColor = [UIColor colorWithRed:0.52 green:0.68 blue:1.0 alpha:1.0];
    self.masterSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    [self.masterSwitch addTarget:self action:@selector(_masterSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [topBar addSubview:self.masterSwitch];

    [NSLayoutConstraint activateConstraints:@[
        [topBar.topAnchor constraintEqualToAnchor:content.topAnchor constant:10.0],
        [topBar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [topBar.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],
        [topBar.heightAnchor constraintEqualToConstant:52.0],

        [emblemIv.leadingAnchor constraintEqualToAnchor:topBar.leadingAnchor constant:12.0],
        [emblemIv.centerYAnchor constraintEqualToAnchor:topBar.centerYAnchor],
        [emblemIv.widthAnchor constraintEqualToConstant:30.0],
        [emblemIv.heightAnchor constraintEqualToConstant:30.0],

        [enableTitle.leadingAnchor constraintEqualToAnchor:emblemIv.trailingAnchor constant:10.0],
        [enableTitle.centerYAnchor constraintEqualToAnchor:topBar.centerYAnchor],
        [self.masterSwitch.trailingAnchor constraintEqualToAnchor:topBar.trailingAnchor constant:-12.0],
        [self.masterSwitch.centerYAnchor constraintEqualToAnchor:topBar.centerYAnchor]
    ]];

    // 2. Swipeable Live Phone Preview Carousel (4 styles with side peeking!)
    self.carouselScrollView = [[UIScrollView alloc] init];
    self.carouselScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.carouselScrollView.showsHorizontalScrollIndicator = NO;
    self.carouselScrollView.decelerationRate = UIScrollViewDecelerationRateFast;
    self.carouselScrollView.delegate = self;
    [content addSubview:self.carouselScrollView];

    NSMutableArray<CDPhonePreviewCard *> *cards = [NSMutableArray arrayWithCapacity:4];
    for (NSInteger i = 0; i < 4; i++) {
        CDPhonePreviewCard *card = [[CDPhonePreviewCard alloc] initWithStyle:(CDClockStyle)i frame:CGRectMake(0, 0, 168, 310)];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_previewCardTapped:)];
        [card addGestureRecognizer:tap];
        card.tag = i;
        [self.carouselScrollView addSubview:card];
        [cards addObject:card];
    }
    self.previewCards = cards;

    // Style Name Pill + Page Dots below mockup
    self.styleNameLabel = [[UILabel alloc] init];
    self.styleNameLabel.textColor = [UIColor colorWithWhite:0.95 alpha:1.0];
    self.styleNameLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    self.styleNameLabel.textAlignment = NSTextAlignmentCenter;
    self.styleNameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:self.styleNameLabel];

    self.stylePageControl = [[UIPageControl alloc] init];
    self.stylePageControl.numberOfPages = 4;
    self.stylePageControl.currentPageIndicatorTintColor = [UIColor whiteColor];
    self.stylePageControl.pageIndicatorTintColor = [UIColor colorWithWhite:0.35 alpha:1.0];
    self.stylePageControl.translatesAutoresizingMaskIntoConstraints = NO;
    [self.stylePageControl addTarget:self action:@selector(_pageControlChanged:) forControlEvents:UIControlEventValueChanged];
    [content addSubview:self.stylePageControl];

    [NSLayoutConstraint activateConstraints:@[
        [self.carouselScrollView.topAnchor constraintEqualToAnchor:topBar.bottomAnchor constant:12.0],
        [self.carouselScrollView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.carouselScrollView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.carouselScrollView.heightAnchor constraintEqualToConstant:316.0],

        [self.styleNameLabel.topAnchor constraintEqualToAnchor:self.carouselScrollView.bottomAnchor constant:6.0],
        [self.styleNameLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [self.styleNameLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],

        [self.stylePageControl.topAnchor constraintEqualToAnchor:self.styleNameLabel.bottomAnchor constant:2.0],
        [self.stylePageControl.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [self.stylePageControl.heightAnchor constraintEqualToConstant:20.0]
    ]];

    // 3. Bottom Rounded Pixel Control Sheet Card (#1A1C22, 26pt radius)
    UIView *sheetCard = [[UIView alloc] init];
    sheetCard.backgroundColor = [UIColor colorWithRed:0.125 green:0.133 blue:0.16 alpha:1.0];
    sheetCard.layer.cornerRadius = 26.0;
    sheetCard.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:sheetCard];

    // Scrollable Pill Tabs Row (Цвет | Размер | Глубина | Контур | Шторка)
    UIScrollView *tabsScroll = [[UIScrollView alloc] init];
    tabsScroll.showsHorizontalScrollIndicator = NO;
    tabsScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [sheetCard addSubview:tabsScroll];

    UIStackView *tabsStack = [[UIStackView alloc] init];
    tabsStack.axis = UILayoutConstraintAxisHorizontal;
    tabsStack.distribution = UIStackViewDistributionFillProportionally;
    tabsStack.spacing = 6.0;
    tabsStack.translatesAutoresizingMaskIntoConstraints = NO;
    [tabsScroll addSubview:tabsStack];

    NSArray<NSString *> *tabTitles = @[
        [self cd_loc:@"TAB_COLOR" fallback:@"Цвет"],
        [self cd_loc:@"TAB_SIZE" fallback:@"Размер"],
        [self cd_loc:@"TAB_DEPTH" fallback:@"Глубина"],
        [self cd_loc:@"TAB_CONTOUR" fallback:@"Контур"],
        @"iPhone Duo",
        [self cd_loc:@"TAB_SHADE" fallback:@"Шторка"]
    ];
    NSMutableArray<UIButton *> *tabBtns = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)tabTitles.count; i++) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        [btn setTitle:[NSString stringWithFormat:@"   %@   ", tabTitles[(NSUInteger)i]] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        btn.layer.cornerRadius = 16.0;
        btn.tag = i;
        [btn addTarget:self action:@selector(_tabTapped:) forControlEvents:UIControlEventTouchUpInside];
        [tabsStack addArrangedSubview:btn];
        [tabBtns addObject:btn];
    }
    self.tabButtons = tabBtns;

    UIView *panelHost = [[UIView alloc] init];
    panelHost.translatesAutoresizingMaskIntoConstraints = NO;
    [sheetCard addSubview:panelHost];

    UIView *colorPanel = [self _buildColorTabPanel];
    UIView *sizePanel = [self _buildSizeTabPanel];
    UIView *depthPanel = [self _buildDepthTabPanel];
    UIView *contourPanel = [self _buildContourTabPanel];
    UIView *duoPanel = [self _buildDuoTabPanel];
    UIView *shadePanel = [self _buildShadeTabPanel];
    self.tabPanels = @[ colorPanel, sizePanel, depthPanel, contourPanel, duoPanel, shadePanel ];

    NSMutableArray<NSLayoutConstraint *> *botConstraints = [NSMutableArray array];
    for (UIView *p in self.tabPanels) {
        p.translatesAutoresizingMaskIntoConstraints = NO;
        [panelHost addSubview:p];
        NSLayoutConstraint *bot = [p.bottomAnchor constraintEqualToAnchor:panelHost.bottomAnchor];
        [botConstraints addObject:bot];
        [NSLayoutConstraint activateConstraints:@[
            [p.topAnchor constraintEqualToAnchor:panelHost.topAnchor],
            [p.leadingAnchor constraintEqualToAnchor:panelHost.leadingAnchor],
            [p.trailingAnchor constraintEqualToAnchor:panelHost.trailingAnchor]
        ]];
    }
    self.tabBottomConstraints = botConstraints;

    [NSLayoutConstraint activateConstraints:@[
        [sheetCard.topAnchor constraintEqualToAnchor:self.stylePageControl.bottomAnchor constant:10.0],
        [sheetCard.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [sheetCard.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [sheetCard.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24.0],

        [tabsScroll.topAnchor constraintEqualToAnchor:sheetCard.topAnchor constant:14.0],
        [tabsScroll.leadingAnchor constraintEqualToAnchor:sheetCard.leadingAnchor constant:14.0],
        [tabsScroll.trailingAnchor constraintEqualToAnchor:sheetCard.trailingAnchor constant:-14.0],
        [tabsScroll.heightAnchor constraintEqualToConstant:34.0],

        [tabsStack.topAnchor constraintEqualToAnchor:tabsScroll.topAnchor],
        [tabsStack.bottomAnchor constraintEqualToAnchor:tabsScroll.bottomAnchor],
        [tabsStack.leadingAnchor constraintEqualToAnchor:tabsScroll.leadingAnchor],
        [tabsStack.trailingAnchor constraintEqualToAnchor:tabsScroll.trailingAnchor],
        [tabsStack.heightAnchor constraintEqualToAnchor:tabsScroll.heightAnchor],

        [panelHost.topAnchor constraintEqualToAnchor:tabsScroll.bottomAnchor constant:16.0],
        [panelHost.leadingAnchor constraintEqualToAnchor:sheetCard.leadingAnchor constant:16.0],
        [panelHost.trailingAnchor constraintEqualToAnchor:sheetCard.trailingAnchor constant:-16.0],
        [panelHost.bottomAnchor constraintEqualToAnchor:sheetCard.bottomAnchor constant:-18.0]
    ]];

    [self _selectTab:0];
}

- (UIView *)_makeSwitchRowWithTitle:(NSString *)title outSwitch:(UISwitch **)outSw action:(SEL)action {
    UIView *row = [[UIView alloc] init];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    lbl.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    lbl.numberOfLines = 0;
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:lbl];

    UISwitch *sw = [[UISwitch alloc] init];
    sw.onTintColor = [UIColor colorWithRed:0.52 green:0.68 blue:1.0 alpha:1.0];
    sw.translatesAutoresizingMaskIntoConstraints = NO;
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [row addSubview:sw];

    [NSLayoutConstraint activateConstraints:@[
        [lbl.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [lbl.trailingAnchor constraintLessThanOrEqualToAnchor:sw.leadingAnchor constant:-10.0],
        [lbl.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [sw.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [sw.topAnchor constraintEqualToAnchor:row.topAnchor constant:2.0],
        [sw.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-2.0]
    ]];

    if (outSw) *outSw = sw;
    return row;
}

- (CDMaterialSliderRow *)_addSliderToStack:(UIStackView *)stack
                                     title:(NSString *)title
                                       key:(NSString *)key
                                       min:(float)minVal
                                       max:(float)maxVal
                                    suffix:(NSString *)suffix
                                  decimals:(NSInteger)decimals
                                 asPercent:(BOOL)asPercent
                                    rescan:(BOOL)rescan {
    CDMaterialSliderRow *row = [[CDMaterialSliderRow alloc] initWithTitle:title
                                                                  prefKey:key
                                                                      min:minVal
                                                                      max:maxVal
                                                                   suffix:suffix
                                                                 decimals:decimals
                                                                asPercent:asPercent];
    __weak typeof(self) weakSelf = self;
    row.onValueChanged = ^(float value, BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf _setPrefValue:@(value) forKey:key notifyRescan:(rescan && finished)];
    };
    self.sliders[key] = row;
    [stack addArrangedSubview:row];
    return row;
}

- (UIButton *)_makeTileButtonWithTitle:(NSString *)title symbol:(NSString *)symbolName destructive:(BOOL)destructive action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.backgroundColor = destructive
        ? [UIColor colorWithRed:0.32 green:0.14 blue:0.16 alpha:1.0]
        : [UIColor colorWithRed:0.18 green:0.19 blue:0.23 alpha:1.0];
    btn.layer.cornerRadius = 16.0;
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];

    UIImage *icon = [UIImage systemImageNamed:symbolName];
    UIImageView *iv = [[UIImageView alloc] initWithImage:icon];
    iv.tintColor = destructive ? [UIColor colorWithRed:1.0 green:0.55 blue:0.58 alpha:1.0] : [UIColor colorWithRed:0.74 green:0.84 blue:1.0 alpha:1.0];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    iv.userInteractionEnabled = NO;
    [btn addSubview:iv];

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.textColor = [UIColor whiteColor];
    lbl.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    lbl.textAlignment = NSTextAlignmentCenter;
    lbl.numberOfLines = 2;
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    lbl.userInteractionEnabled = NO;
    [btn addSubview:lbl];

    [NSLayoutConstraint activateConstraints:@[
        [btn.heightAnchor constraintEqualToConstant:72.0],
        [iv.topAnchor constraintEqualToAnchor:btn.topAnchor constant:12.0],
        [iv.centerXAnchor constraintEqualToAnchor:btn.centerXAnchor],
        [iv.widthAnchor constraintEqualToConstant:22.0],
        [iv.heightAnchor constraintEqualToConstant:22.0],
        [lbl.topAnchor constraintEqualToAnchor:iv.bottomAnchor constant:6.0],
        [lbl.leadingAnchor constraintEqualToAnchor:btn.leadingAnchor constant:4.0],
        [lbl.trailingAnchor constraintEqualToAnchor:btn.trailingAnchor constant:-4.0]
    ]];
    return btn;
}

#pragma mark - Tab 0: Color & Material (Pixel Circular Color Swatches!)

- (UIView *)_buildColorTabPanel {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14.0;

    // Horizontal circular color swatch picker (matching Screenshot 2!)
    UIScrollView *swatchScroll = [[UIScrollView alloc] init];
    swatchScroll.showsHorizontalScrollIndicator = NO;
    swatchScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [swatchScroll.heightAnchor constraintEqualToConstant:62.0].active = YES;

    UIStackView *swatchRow = [[UIStackView alloc] init];
    swatchRow.axis = UILayoutConstraintAxisHorizontal;
    swatchRow.spacing = 12.0;
    swatchRow.alignment = UIStackViewAlignmentCenter;
    swatchRow.translatesAutoresizingMaskIntoConstraints = NO;
    [swatchScroll addSubview:swatchRow];

    [NSLayoutConstraint activateConstraints:@[
        [swatchRow.topAnchor constraintEqualToAnchor:swatchScroll.topAnchor],
        [swatchRow.bottomAnchor constraintEqualToAnchor:swatchScroll.bottomAnchor],
        [swatchRow.leadingAnchor constraintEqualToAnchor:swatchScroll.leadingAnchor constant:2.0],
        [swatchRow.trailingAnchor constraintEqualToAnchor:swatchScroll.trailingAnchor constant:-2.0],
        [swatchRow.heightAnchor constraintEqualToAnchor:swatchScroll.heightAnchor]
    ]];

    NSArray<UIColor *> *presetColors = @[
        [UIColor whiteColor],                                           // 0 White
        [UIColor colorWithRed:0.65 green:0.70 blue:0.78 alpha:1.0],     // 1 Adaptive (split icon)
        [UIColor colorWithRed:0.55 green:0.91 blue:0.99 alpha:1.0],     // 2 Cyan
        [UIColor colorWithRed:0.66 green:0.78 blue:1.00 alpha:1.0],     // 3 Sky Blue
        [UIColor colorWithRed:0.85 green:0.71 blue:1.00 alpha:1.0],     // 4 Lavender
        [UIColor colorWithRed:1.00 green:0.65 blue:0.71 alpha:1.0],     // 5 Pixel Coral
        [UIColor colorWithRed:0.99 green:0.89 blue:0.75 alpha:1.0],     // 6 Warm Cream
        [UIColor colorWithRed:1.00 green:0.84 blue:0.50 alpha:1.0],     // 7 Gold
        [UIColor colorWithRed:0.60 green:0.96 blue:0.88 alpha:1.0],     // 8 Mint
        [UIColor colorWithRed:0.22 green:0.24 blue:0.29 alpha:1.0]      // 9 Custom HEX
    ];

    // Order so Adaptive appears first like Pixel screenshot, then White, Coral, etc.
    NSArray<NSNumber *> *displayOrder = @[ @1, @0, @5, @6, @2, @3, @4, @7, @8, @9 ];
    NSMutableArray<UIButton *> *swatchBtns = [NSMutableArray array];

    for (NSNumber *presetNum in displayOrder) {
        NSInteger pIdx = [presetNum integerValue];
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.tag = pIdx;
        btn.layer.cornerRadius = 16.0;
        btn.layer.borderWidth = 2.0;
        btn.layer.borderColor = [UIColor clearColor].CGColor;
        btn.translatesAutoresizingMaskIntoConstraints = NO;
        [btn.widthAnchor constraintEqualToConstant:52.0].active = YES;
        [btn.heightAnchor constraintEqualToConstant:52.0].active = YES;
        [btn addTarget:self action:@selector(_colorSwatchTapped:) forControlEvents:UIControlEventTouchUpInside];

        UIView *circle = [[UIView alloc] initWithFrame:CGRectMake(7, 7, 38, 38)];
        circle.layer.cornerRadius = 19.0;
        circle.layer.masksToBounds = YES;
        circle.backgroundColor = presetColors[(NSUInteger)pIdx];
        circle.userInteractionEnabled = NO;
        [btn addSubview:circle];

        if (pIdx == CDColorPresetAdaptive) {
            // Iconic Pixel split-tone adaptive circle!
            UIView *topHalf = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 38, 19)];
            topHalf.backgroundColor = [UIColor whiteColor];
            UIView *botLeft = [[UIView alloc] initWithFrame:CGRectMake(0, 19, 19, 19)];
            botLeft.backgroundColor = [UIColor colorWithRed:0.42 green:0.46 blue:0.55 alpha:1.0];
            UIView *botRight = [[UIView alloc] initWithFrame:CGRectMake(19, 19, 19, 19)];
            botRight.backgroundColor = [UIColor colorWithRed:0.98 green:0.56 blue:0.65 alpha:1.0];
            [circle addSubview:topHalf];
            [circle addSubview:botLeft];
            [circle addSubview:botRight];
        } else if (pIdx == CDColorPresetCustomHex) {
            UILabel *hexLbl = [[UILabel alloc] initWithFrame:circle.bounds];
            hexLbl.text = @"#";
            hexLbl.textColor = [UIColor whiteColor];
            hexLbl.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightBold];
            hexLbl.textAlignment = NSTextAlignmentCenter;
            [circle addSubview:hexLbl];
        }

        [swatchRow addArrangedSubview:btn];
        [swatchBtns addObject:btn];
    }
    self.colorSwatchButtons = swatchBtns;
    [stack addArrangedSubview:swatchScroll];

    // Material Toggle (Стекло / Монолит — matching iOS 26 screenshot!)
    self.materialControl = [[UISegmentedControl alloc] initWithItems:@[
        [self cd_loc:@"MATERIAL_GLASS" fallback:@"Стекло (Glass)"],
        [self cd_loc:@"MATERIAL_SOLID" fallback:@"Монолит"]
    ]];
    self.materialControl.selectedSegmentTintColor = [UIColor whiteColor];
    [self.materialControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor blackColor] } forState:UIControlStateSelected];
    [self.materialControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor colorWithWhite:0.78 alpha:1.0] } forState:UIControlStateNormal];
    [self.materialControl addTarget:self action:@selector(_materialChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:self.materialControl];

    [self _addSliderToStack:stack title:[self cd_loc:@"CLOCK_OPACITY" fallback:@"Прозрачность часов"]
                        key:@"clockOpacity" min:0.15f max:1.0f suffix:@"%" decimals:0 asPercent:YES rescan:NO];
    [self _addSliderToStack:stack title:[self cd_loc:@"SHADOW_STRENGTH" fallback:@"Объёмная тень"]
                        key:@"shadowStrength" min:0.0f max:1.0f suffix:@"%" decimals:0 asPercent:YES rescan:NO];

    return stack;
}

#pragma mark - Tab 1: Size & Layout

- (UIView *)_buildSizeTabPanel {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10.0;

    [self _addSliderToStack:stack title:[self cd_loc:@"FONT_WEIGHT" fallback:@"Толщина шрифта"]
                        key:@"fontWeight" min:-0.8f max:0.8f suffix:@"" decimals:2 asPercent:NO rescan:NO];
    [self _addSliderToStack:stack title:[self cd_loc:@"CLOCK_HEIGHT" fallback:@"Высота (Длина)"]
                        key:@"clockHeight" min:0.7f max:2.8f suffix:@"x" decimals:2 asPercent:NO rescan:NO];
    [self _addSliderToStack:stack title:[self cd_loc:@"CLOCK_SCALE" fallback:@"Общий масштаб"]
                        key:@"clockScale" min:0.6f max:1.6f suffix:@"x" decimals:2 asPercent:NO rescan:NO];
    [self _addSliderToStack:stack title:[self cd_loc:@"OFFSET_X" fallback:@"Смещение по X"]
                        key:@"offsetX" min:-120.0f max:120.0f suffix:@" pt" decimals:0 asPercent:NO rescan:NO];
    [self _addSliderToStack:stack title:[self cd_loc:@"OFFSET_Y" fallback:@"Смещение по Y"]
                        key:@"offsetY" min:-120.0f max:220.0f suffix:@" pt" decimals:0 asPercent:NO rescan:NO];

    UISwitch *dateSw = nil;
    UIView *dateRow = [self _makeSwitchRowWithTitle:[self cd_loc:@"SHOW_DATE" fallback:@"Показывать дату"]
                                          outSwitch:&dateSw
                                             action:@selector(_showDateChanged:)];
    self.showDateSwitch = dateSw;
    [stack addArrangedSubview:dateRow];

    self.timeFormatControl = [[UISegmentedControl alloc] initWithItems:@[
        [self cd_loc:@"TIME_FORMAT_AUTO" fallback:@"Авто"],
        @"24ч",
        @"12ч"
    ]];
    self.timeFormatControl.selectedSegmentTintColor = [UIColor whiteColor];
    [self.timeFormatControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor blackColor] } forState:UIControlStateSelected];
    [self.timeFormatControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor colorWithWhite:0.78 alpha:1.0] } forState:UIControlStateNormal];
    [self.timeFormatControl addTarget:self action:@selector(_timeFormatChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:self.timeFormatControl];

    return stack;
}

#pragma mark - Tab 2: Universal Depth & Wallpaper

- (UIView *)_buildDepthTabPanel {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;

    UISwitch *depthSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:[self cd_loc:@"UNIVERSAL_DEPTH_ENABLED" fallback:@"Эффект глубины на всех обоях"]
                                                  outSwitch:&depthSw
                                                     action:@selector(_depthEnabledChanged:)]];
    self.depthEnabledSwitch = depthSw;

    self.layerPriorityControl = [[UISegmentedControl alloc] initWithItems:@[
        [self cd_loc:@"PRIORITY_SUBJECT_TOP" fallback:@"Объект сверху"],
        [self cd_loc:@"PRIORITY_CLOCK_TOP" fallback:@"Часы сверху"]
    ]];
    self.layerPriorityControl.selectedSegmentTintColor = [UIColor whiteColor];
    [self.layerPriorityControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor blackColor] } forState:UIControlStateSelected];
    [self.layerPriorityControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor colorWithWhite:0.78 alpha:1.0] } forState:UIControlStateNormal];
    [self.layerPriorityControl addTarget:self action:@selector(_layerPriorityChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:self.layerPriorityControl];

    [self _addSliderToStack:stack title:[self cd_loc:@"DEPTH_OPACITY" fallback:@"Прозрачность вырезки"]
                        key:@"depthOpacity" min:0.0f max:1.0f suffix:@"%" decimals:0 asPercent:YES rescan:NO];
    [self _addSliderToStack:stack title:[self cd_loc:@"DEPTH_SENSITIVITY" fallback:@"Чувствительность выделения"]
                        key:@"depthSensitivity" min:0.10f max:0.90f suffix:@"%" decimals:0 asPercent:YES rescan:YES];
    [self _addSliderToStack:stack title:[self cd_loc:@"DEPTH_FEATHER" fallback:@"Мягкость краёв"]
                        key:@"depthFeather" min:0.0f max:6.0f suffix:@" px" decimals:1 asPercent:NO rescan:YES];

    UISwitch *photoSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:[self cd_loc:@"USE_CUSTOM_PHOTO" fallback:@"Своё фото для вырезки"]
                                                  outSwitch:&photoSw
                                                     action:@selector(_customPhotoChanged:)]];
    self.customPhotoSwitch = photoSw;

    // Quick-action tile strip (matching Pixel quick-action tiles in Screenshots 3 & 4!)
    UIStackView *tileRow = [[UIStackView alloc] init];
    tileRow.axis = UILayoutConstraintAxisHorizontal;
    tileRow.distribution = UIStackViewDistributionFillEqually;
    tileRow.spacing = 10.0;
    [tileRow addArrangedSubview:[self _makeTileButtonWithTitle:@"Выбрать\nфото" symbol:@"photo.on.rectangle" destructive:NO action:@selector(_pickPhotoTapped)]];
    [tileRow addArrangedSubview:[self _makeTileButtonWithTitle:@"Перескан.\nобои" symbol:@"arrow.clockwise" destructive:NO action:@selector(_rescanTapped)]];
    [stack addArrangedSubview:tileRow];

    return stack;
}

#pragma mark - Tab 3: Object Contour & Actions

- (UIView *)_buildContourTabPanel {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;

    UISwitch *contourSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:[self cd_loc:@"CONTOUR_ENABLED" fallback:@"Окантовка объекта / учёт фона"]
                                                  outSwitch:&contourSw
                                                     action:@selector(_contourEnabledChanged:)]];
    self.contourEnabledSwitch = contourSw;

    [self _addSliderToStack:stack title:[self cd_loc:@"CONTOUR_STRENGTH" fallback:@"Сила окантовки"]
                        key:@"contourStrength" min:0.0f max:1.0f suffix:@"%" decimals:0 asPercent:YES rescan:NO];
    [self _addSliderToStack:stack title:[self cd_loc:@"CONTOUR_GAP" fallback:@"Отступ от объекта"]
                        key:@"contourGap" min:-45.0f max:45.0f suffix:@" pt" decimals:0 asPercent:NO rescan:NO];

    UIStackView *actionRow = [[UIStackView alloc] init];
    actionRow.axis = UILayoutConstraintAxisHorizontal;
    actionRow.distribution = UIStackViewDistributionFillEqually;
    actionRow.spacing = 10.0;
    [actionRow addArrangedSubview:[self _makeTileButtonWithTitle:@"Respring\nSpringBoard" symbol:@"gobackward" destructive:NO action:@selector(cd_respringTapped)]];
    [actionRow addArrangedSubview:[self _makeTileButtonWithTitle:@"Сбросить\nвсё" symbol:@"trash" destructive:YES action:@selector(_resetTapped)]];
    [stack addArrangedSubview:actionRow];

    return stack;
}

#pragma mark - Tab 4: iPhone Duo Unfolding & Tilt Effect

- (UIView *)_buildDuoTabPanel {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;

    UILabel *duoHeader = [[UILabel alloc] init];
    duoHeader.text = @"Эффект раскладывания iPhone Duo (гироскоп)";
    duoHeader.textColor = [UIColor colorWithRed:0.66 green:0.78 blue:1.0 alpha:1.0];
    duoHeader.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
    [stack addArrangedSubview:duoHeader];

    UISwitch *duoSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:@"Эффект при наклоне (3D + иней)"
                                                  outSwitch:&duoSw
                                                     action:@selector(_duoTiltChanged:)]];
    self.duoTiltSwitch = duoSw;

    self.duoHingeControl = [[UISegmentedControl alloc] initWithItems:@[ @"Авто", @"Левый шарнир", @"Только 3D" ]];
    self.duoHingeControl.selectedSegmentTintColor = [UIColor whiteColor];
    [self.duoHingeControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor blackColor] } forState:UIControlStateSelected];
    [self.duoHingeControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor colorWithWhite:0.78 alpha:1.0] } forState:UIControlStateNormal];
    [self.duoHingeControl addTarget:self action:@selector(_duoHingeChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:self.duoHingeControl];

    [self _addSliderToStack:stack title:@"Сила наклона и 3D-перспективы"
                        key:@"duoIntensity" min:0.2f max:1.8f suffix:@"x" decimals:2 asPercent:NO rescan:NO];
    [self _addSliderToStack:stack title:@"Морозное размытие (Frost Glass)"
                        key:@"duoFrostStrength" min:0.0f max:1.0f suffix:@"%" decimals:0 asPercent:YES rescan:NO];
    [self _addSliderToStack:stack title:@"Блик стекла (Glass Sheen)"
                        key:@"duoGlassSheen" min:0.0f max:1.0f suffix:@"%" decimals:0 asPercent:YES rescan:NO];

    UISwitch *wakeSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:@"Волна раскрытия при включении экрана"
                                                  outSwitch:&wakeSw
                                                     action:@selector(_duoUnfoldWakeChanged:)]];
    self.duoUnfoldWakeSwitch = wakeSw;

    return stack;
}

#pragma mark - Tab 4: Pixel Control Center Shade & Lock Screen Notifications

- (UIView *)_buildShadeTabPanel {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;

    UILabel *notifHeader = [[UILabel alloc] init];
    notifHeader.text = @"Экран блокировки";
    notifHeader.textColor = [UIColor colorWithRed:0.66 green:0.78 blue:1.0 alpha:1.0];
    notifHeader.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
    [stack addArrangedSubview:notifHeader];

    UISwitch *hideNotifSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:@"Скрыть уведомления на экране блокировки"
                                                  outSwitch:&hideNotifSw
                                                     action:@selector(_hideLockNotifsChanged:)]];
    self.hideLockNotifsSwitch = hideNotifSw;

    UISwitch *hideHintSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:@"Скрыть «Нет старых уведомлений»"
                                                  outSwitch:&hideHintSw
                                                     action:@selector(_hideNoNotifHintChanged:)]];
    self.hideNoNotifHintSwitch = hideHintSw;

    UISwitch *pinSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:@"Кнопки PIN-кода в стиле Pixel"
                                                  outSwitch:&pinSw
                                                     action:@selector(_pixelPasscodeChanged:)]];
    self.pixelPasscodeSwitch = pinSw;

    UIView *sep = [[UIView alloc] init];
    sep.backgroundColor = [UIColor colorWithWhite:0.24 alpha:1.0];
    sep.translatesAutoresizingMaskIntoConstraints = NO;
    [sep.heightAnchor constraintEqualToConstant:1.0].active = YES;
    [stack addArrangedSubview:sep];

    UILabel *shadeHeader = [[UILabel alloc] init];
    shadeHeader.text = @"Пиксельная шторка (Пункт управления)";
    shadeHeader.textColor = [UIColor colorWithRed:0.66 green:0.78 blue:1.0 alpha:1.0];
    shadeHeader.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
    [stack addArrangedSubview:shadeHeader];

    UISwitch *shadeSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:@"Включить шторку Pixel Material You"
                                                  outSwitch:&shadeSw
                                                     action:@selector(_pixelShadeChanged:)]];
    self.pixelShadeSwitch = shadeSw;

    // Circular shade theme palette (Peach Photo 1, Lavender Photo 2, Mint, Sand, Sky, Adaptive)
    UIScrollView *themeScroll = [[UIScrollView alloc] init];
    themeScroll.showsHorizontalScrollIndicator = NO;
    themeScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [themeScroll.heightAnchor constraintEqualToConstant:58.0].active = YES;

    UIStackView *themeRow = [[UIStackView alloc] init];
    themeRow.axis = UILayoutConstraintAxisHorizontal;
    themeRow.spacing = 12.0;
    themeRow.alignment = UIStackViewAlignmentCenter;
    themeRow.translatesAutoresizingMaskIntoConstraints = NO;
    [themeScroll addSubview:themeRow];
    [NSLayoutConstraint activateConstraints:@[
        [themeRow.topAnchor constraintEqualToAnchor:themeScroll.topAnchor],
        [themeRow.bottomAnchor constraintEqualToAnchor:themeScroll.bottomAnchor],
        [themeRow.leadingAnchor constraintEqualToAnchor:themeScroll.leadingAnchor constant:2.0],
        [themeRow.trailingAnchor constraintEqualToAnchor:themeScroll.trailingAnchor constant:-2.0],
        [themeRow.heightAnchor constraintEqualToAnchor:themeScroll.heightAnchor]
    ]];

    NSArray<UIColor *> *shadeColors = @[
        [UIColor colorWithRed:0.98 green:0.85 blue:0.84 alpha:1.0], // 0 Peach (Photo 1)
        [UIColor colorWithRed:0.78 green:0.80 blue:1.00 alpha:1.0], // 1 Lavender (Photo 2)
        [UIColor colorWithRed:0.72 green:0.95 blue:0.85 alpha:1.0], // 2 Mint
        [UIColor colorWithRed:0.99 green:0.89 blue:0.72 alpha:1.0], // 3 Sand
        [UIColor colorWithRed:0.73 green:0.89 blue:1.00 alpha:1.0], // 4 Sky
        [UIColor colorWithRed:0.65 green:0.70 blue:0.78 alpha:1.0]  // 5 Adaptive
    ];
    NSMutableArray<UIButton *> *themeBtns = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)shadeColors.count; i++) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.tag = i;
        btn.layer.cornerRadius = 15.0;
        btn.layer.borderWidth = 2.0;
        btn.layer.borderColor = [UIColor clearColor].CGColor;
        btn.translatesAutoresizingMaskIntoConstraints = NO;
        [btn.widthAnchor constraintEqualToConstant:48.0].active = YES;
        [btn.heightAnchor constraintEqualToConstant:48.0].active = YES;
        [btn addTarget:self action:@selector(_shadeThemeTapped:) forControlEvents:UIControlEventTouchUpInside];

        UIView *c = [[UIView alloc] initWithFrame:CGRectMake(6, 6, 36, 36)];
        c.layer.cornerRadius = 18.0;
        c.layer.masksToBounds = YES;
        c.backgroundColor = shadeColors[(NSUInteger)i];
        c.userInteractionEnabled = NO;
        [btn addSubview:c];

        if (i == CDShadeThemeAdaptive) {
            UIView *topHalf = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 36, 18)];
            topHalf.backgroundColor = [UIColor whiteColor];
            UIView *botLeft = [[UIView alloc] initWithFrame:CGRectMake(0, 18, 18, 18)];
            botLeft.backgroundColor = [UIColor colorWithRed:0.98 green:0.85 blue:0.84 alpha:1.0];
            UIView *botRight = [[UIView alloc] initWithFrame:CGRectMake(18, 18, 18, 18)];
            botRight.backgroundColor = [UIColor colorWithRed:0.78 green:0.80 blue:1.00 alpha:1.0];
            [c addSubview:topHalf];
            [c addSubview:botLeft];
            [c addSubview:botRight];
        }

        [themeRow addArrangedSubview:btn];
        [themeBtns addObject:btn];
    }
    self.shadeThemeButtons = themeBtns;
    [stack addArrangedSubview:themeScroll];

    self.shadeBackdropControl = [[UISegmentedControl alloc] initWithItems:@[ @"OLED", @"Графит", @"Стекло" ]];
    self.shadeBackdropControl.selectedSegmentTintColor = [UIColor whiteColor];
    [self.shadeBackdropControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor blackColor] } forState:UIControlStateSelected];
    [self.shadeBackdropControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor colorWithWhite:0.78 alpha:1.0] } forState:UIControlStateNormal];
    [self.shadeBackdropControl addTarget:self action:@selector(_shadeBackdropChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:self.shadeBackdropControl];

    UISwitch *quickSw = nil;
    [stack addArrangedSubview:[self _makeSwitchRowWithTitle:@"Показывать медиаплеер в шторке"
                                                  outSwitch:&quickSw
                                                     action:@selector(_shadeQuickRowChanged:)]];
    self.shadeQuickRowSwitch = quickSw;

    return stack;
}

#pragma mark - Carousel Layout & Synchronization

- (CGFloat)_cardWidth { return 164.0; }
- (CGFloat)_cardSpacing { return 18.0; }

- (void)_layoutCarouselCards {
    CGFloat viewW = CGRectGetWidth(self.carouselScrollView.bounds);
    if (viewW <= 1.0) return;

    CGFloat cardW = [self _cardWidth];
    CGFloat cardH = 304.0;
    CGFloat gap = [self _cardSpacing];
    CGFloat sideInset = (viewW - cardW) * 0.5;

    for (NSInteger i = 0; i < (NSInteger)self.previewCards.count; i++) {
        CDPhonePreviewCard *card = self.previewCards[(NSUInteger)i];
        CGFloat x = sideInset + i * (cardW + gap);
        CGAffineTransform prevT = card.transform;
        card.transform = CGAffineTransformIdentity;
        card.frame = CGRectMake(x, 6.0, cardW, cardH);
        card.transform = prevT;
    }

    CGFloat contentW = sideInset * 2.0 + self.previewCards.count * cardW + (self.previewCards.count - 1) * gap;
    self.carouselScrollView.contentSize = CGSizeMake(contentW, 316.0);
}

- (void)_scrollCarouselToStyle:(CDClockStyle)style animated:(BOOL)animated {
    CGFloat step = [self _cardWidth] + [self _cardSpacing];
    CGPoint target = CGPointMake((CGFloat)style * step, 0.0);
    [self.carouselScrollView setContentOffset:target animated:animated];
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)targetContentOffset {
    if (scrollView != self.carouselScrollView) return;
    CGFloat step = [self _cardWidth] + [self _cardSpacing];
    NSInteger idx = (NSInteger)llround(targetContentOffset->x / step);
    if (idx < 0) idx = 0;
    if (idx >= (NSInteger)self.previewCards.count) idx = (NSInteger)self.previewCards.count - 1;
    targetContentOffset->x = idx * step;

    if (idx != (NSInteger)[CDPrefs sharedPrefs].clockStyle) {
        [self _setPrefValue:@(idx) forKey:@"clockStyle" notifyRescan:NO];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView != self.carouselScrollView) return;
    CGFloat step = [self _cardWidth] + [self _cardSpacing];
    NSInteger idx = (NSInteger)llround(scrollView.contentOffset.x / step);
    if (idx < 0) idx = 0;
    if (idx >= (NSInteger)self.previewCards.count) idx = (NSInteger)self.previewCards.count - 1;
    if (idx != (NSInteger)[CDPrefs sharedPrefs].clockStyle) {
        [self _setPrefValue:@(idx) forKey:@"clockStyle" notifyRescan:NO];
    }
}

- (void)_previewCardTapped:(UITapGestureRecognizer *)gr {
    NSInteger idx = gr.view.tag;
    [self _scrollCarouselToStyle:(CDClockStyle)idx animated:YES];
    [self _setPrefValue:@(idx) forKey:@"clockStyle" notifyRescan:NO];
}

- (void)_pageControlChanged:(UIPageControl *)pc {
    NSInteger idx = pc.currentPage;
    [self _scrollCarouselToStyle:(CDClockStyle)idx animated:YES];
    [self _setPrefValue:@(idx) forKey:@"clockStyle" notifyRescan:NO];
}

- (void)_selectTab:(NSInteger)index {
    self.activeTabIndex = index;
    for (NSInteger i = 0; i < (NSInteger)self.tabButtons.count; i++) {
        UIButton *b = self.tabButtons[(NSUInteger)i];
        BOOL active = (i == index);
        b.backgroundColor = active ? [UIColor whiteColor] : [UIColor clearColor];
        [b setTitleColor:(active ? [UIColor blackColor] : [UIColor colorWithWhite:0.65 alpha:1.0])
                forState:UIControlStateNormal];
        self.tabPanels[(NSUInteger)i].hidden = !active;
        self.tabBottomConstraints[(NSUInteger)i].active = active;
    }
    [self.view layoutIfNeeded];
}

- (void)_syncControlsFromPrefs {
    CDPrefs *p = [CDPrefs sharedPrefs];
    self.masterSwitch.on = p.enabled;
    self.materialControl.selectedSegmentIndex = (NSInteger)p.materialStyle;
    self.timeFormatControl.selectedSegmentIndex = (NSInteger)p.timeFormat;
    self.layerPriorityControl.selectedSegmentIndex = (NSInteger)p.layerPriority;
    self.showDateSwitch.on = p.showDate;
    self.depthEnabledSwitch.on = p.universalDepthEnabled;
    self.customPhotoSwitch.on = p.useCustomWallpaperImage;
    self.contourEnabledSwitch.on = p.contourEnabled;
    self.hideLockNotifsSwitch.on = p.hideLockScreenNotifications;
    self.hideNoNotifHintSwitch.on = p.hideNoNotificationsText;
    self.pixelShadeSwitch.on = p.pixelControlCenterEnabled;
    self.shadeQuickRowSwitch.on = p.shadeShowQuickRow;
    self.pixelPasscodeSwitch.on = p.pixelPasscodeEnabled;
    self.duoTiltSwitch.on = p.duoTiltEnabled;
    self.duoUnfoldWakeSwitch.on = p.duoUnfoldOnWake;
    self.duoHingeControl.selectedSegmentIndex = (NSInteger)p.duoHingeMode;
    self.shadeBackdropControl.selectedSegmentIndex = (NSInteger)p.shadeBackdrop;

    [self.sliders[@"clockOpacity"] setSliderValue:(float)p.clockOpacity];
    [self.sliders[@"shadowStrength"] setSliderValue:(float)p.shadowStrength];
    [self.sliders[@"fontWeight"] setSliderValue:(float)p.fontWeight];
    [self.sliders[@"clockHeight"] setSliderValue:(float)p.clockHeight];
    [self.sliders[@"clockScale"] setSliderValue:(float)p.clockScale];
    [self.sliders[@"offsetX"] setSliderValue:(float)p.offsetX];
    [self.sliders[@"offsetY"] setSliderValue:(float)p.offsetY];
    [self.sliders[@"depthOpacity"] setSliderValue:(float)p.depthOpacity];
    [self.sliders[@"depthSensitivity"] setSliderValue:(float)p.depthSensitivity];
    [self.sliders[@"depthFeather"] setSliderValue:(float)p.depthFeather];
    [self.sliders[@"contourStrength"] setSliderValue:(float)p.contourStrength];
    [self.sliders[@"contourGap"] setSliderValue:(float)p.contourGap];
    [self.sliders[@"duoIntensity"] setSliderValue:(float)p.duoIntensity];
    [self.sliders[@"duoFrostStrength"] setSliderValue:(float)p.duoFrostStrength];
    [self.sliders[@"duoGlassSheen"] setSliderValue:(float)p.duoGlassSheen];

    [self _updateColorSwatchSelection];
    [self _updateShadeThemeSelection];
}

- (void)_updateShadeThemeSelection {
    NSInteger activeTheme = (NSInteger)[CDPrefs sharedPrefs].shadeTheme;
    for (UIButton *b in self.shadeThemeButtons) {
        BOOL sel = (b.tag == activeTheme);
        b.layer.borderColor = sel ? [UIColor whiteColor].CGColor : [UIColor clearColor].CGColor;
        b.backgroundColor = sel ? [UIColor colorWithWhite:1.0 alpha:0.10] : [UIColor clearColor];
    }
}

- (void)_updateColorSwatchSelection {
    NSInteger activePreset = (NSInteger)[CDPrefs sharedPrefs].colorPreset;
    for (UIButton *b in self.colorSwatchButtons) {
        BOOL sel = (b.tag == activePreset);
        b.layer.borderColor = sel ? [UIColor whiteColor].CGColor : [UIColor clearColor].CGColor;
        b.backgroundColor = sel ? [UIColor colorWithWhite:1.0 alpha:0.10] : [UIColor clearColor];
    }
}

- (void)_refreshPreviewCards {
    CDPrefs *p = [CDPrefs sharedPrefs];
    NSArray<NSString *> *names = @[
        [self cd_loc:@"STYLE_IOS26_TALL" fallback:@"iOS 26 Высокие (Стекло / Монолит)"],
        [self cd_loc:@"STYLE_ADAPTIVE_CONTOUR" fallback:@"One UI — Адаптивная окантовка"],
        [self cd_loc:@"STYLE_PIXEL_STACKED" fallback:@"Pixel — Двухстрочные (17 / 45)"],
        [self cd_loc:@"STYLE_PIXEL_MINIMAL" fallback:@"Pixel — Компактные (17:46)"]
    ];

    NSInteger cur = MAX(0, MIN(3, (NSInteger)p.clockStyle));
    self.styleNameLabel.text = names[(NSUInteger)cur];
    self.stylePageControl.currentPage = cur;

    [UIView animateWithDuration:0.22 animations:^{
        for (NSInteger i = 0; i < (NSInteger)self.previewCards.count; i++) {
            [self.previewCards[(NSUInteger)i] applyWallpaper:self.previewBgImage
                                                    analysis:self.previewAnalysis
                                                       prefs:p
                                                    selected:(i == cur)];
        }
    }];
}

#pragma mark - Control Handlers

- (void)_tabTapped:(UIButton *)btn { [self _selectTab:btn.tag]; }
- (void)_masterSwitchChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"enabled" notifyRescan:NO]; }
- (void)_materialChanged:(UISegmentedControl *)sc { [self _setPrefValue:@(sc.selectedSegmentIndex) forKey:@"materialStyle" notifyRescan:NO]; }
- (void)_timeFormatChanged:(UISegmentedControl *)sc { [self _setPrefValue:@(sc.selectedSegmentIndex) forKey:@"timeFormat" notifyRescan:NO]; }
- (void)_layerPriorityChanged:(UISegmentedControl *)sc { [self _setPrefValue:@(sc.selectedSegmentIndex) forKey:@"layerPriority" notifyRescan:NO]; }
- (void)_showDateChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"showDate" notifyRescan:NO]; }
- (void)_depthEnabledChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"universalDepthEnabled" notifyRescan:NO]; }
- (void)_customPhotoChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"useCustomWallpaperImage" notifyRescan:YES]; }
- (void)_contourEnabledChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"contourEnabled" notifyRescan:NO]; }
- (void)_hideLockNotifsChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"hideLockScreenNotifications" notifyRescan:NO]; }
- (void)_hideNoNotifHintChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"hideNoNotificationsText" notifyRescan:NO]; }
- (void)_pixelShadeChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"pixelControlCenterEnabled" notifyRescan:NO]; }
- (void)_shadeQuickRowChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"shadeShowQuickRow" notifyRescan:NO]; }
- (void)_pixelPasscodeChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"pixelPasscodeEnabled" notifyRescan:NO]; }
- (void)_duoTiltChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"duoTiltEnabled" notifyRescan:NO]; }
- (void)_duoUnfoldWakeChanged:(UISwitch *)s { [self _setPrefValue:@(s.isOn) forKey:@"duoUnfoldOnWake" notifyRescan:NO]; }
- (void)_duoHingeChanged:(UISegmentedControl *)sc { [self _setPrefValue:@(sc.selectedSegmentIndex) forKey:@"duoHingeMode" notifyRescan:NO]; }
- (void)_shadeBackdropChanged:(UISegmentedControl *)sc { [self _setPrefValue:@(sc.selectedSegmentIndex) forKey:@"shadeBackdrop" notifyRescan:NO]; }
- (void)_shadeThemeTapped:(UIButton *)btn {
    [self _setPrefValue:@(btn.tag) forKey:@"shadeTheme" notifyRescan:NO];
    [self _updateShadeThemeSelection];
}

- (void)_colorSwatchTapped:(UIButton *)btn {
    if (btn.tag == CDColorPresetCustomHex) {
        [self _promptCustomHexColor];
        return;
    }
    [self _setPrefValue:@(btn.tag) forKey:@"colorPreset" notifyRescan:NO];
    [self _updateColorSwatchSelection];
}

- (void)_promptCustomHexColor {
    NSString *currentHex = [CDPrefs sharedPrefs].customHexColor ?: @"#FFFFFF";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Свой HEX-цвет"
                                                                   message:@"Введите цвет в формате #RRGGBB (например #FFA8B8)."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = currentHex;
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *entered = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (entered.length == 0) return;
        if (![entered hasPrefix:@"#"]) entered = [@"#" stringByAppendingString:entered];
        [self _setPrefValue:entered forKey:@"customHexColor" notifyRescan:NO];
        [self _setPrefValue:@(CDColorPresetCustomHex) forKey:@"colorPreset" notifyRescan:NO];
        [self _updateColorSwatchSelection];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)_pickPhotoTapped {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker
didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:^{
        if (!img) return;
        NSData *jpeg = UIImageJPEGRepresentation(img, 0.92);
        if (jpeg && [jpeg writeToFile:kCDCustomWallpaperPath atomically:YES]) {
            [self _setPrefValue:@YES forKey:@"useCustomWallpaperImage" notifyRescan:YES];
            [self _syncControlsFromPrefs];
        }
    }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)_rescanTapped {
    [[CDWallpaperAnalyzer sharedAnalyzer] invalidateCache];
    [self _loadPreviewAssetsForceRescan:YES];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kCDPrefsRescanWallpaperNotification,
                                         NULL, NULL, YES);

    UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"Обои пересканированы"
                                                                message:@"Глубина и контур объекта обновлены."
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ok addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ok animated:YES completion:nil];
}

- (void)cd_respringTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Выполнить Respring?"
                                                                   message:@"SpringBoard перезапустится для применения всех изменений."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Respring" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        pid_t pid;
        const char *sbreloadPath = ROOT_PATH("/usr/bin/sbreload");
        if (access(sbreloadPath, X_OK) == 0) {
            const char *args[] = {"sbreload", NULL};
            posix_spawn(&pid, sbreloadPath, NULL, NULL, (char *const *)args, environ);
            return;
        }
        const char *killallPath = ROOT_PATH("/usr/bin/killall");
        if (access(killallPath, X_OK) == 0) {
            const char *sbArgs[] = {"killall", "-9", "backboardd", NULL};
            posix_spawn(&pid, killallPath, NULL, NULL, (char *const *)sbArgs, environ);
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)_resetTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Сбросить настройки?"
                                                                   message:@"Все стили, цвета, контур и глубина вернутся к стандартным."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Сбросить" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSArray<NSString *> *keys = @[
            @"enabled",
            @"clockStyle", @"materialStyle", @"fontWeight", @"clockHeight", @"clockScale",
            @"offsetX", @"offsetY", @"showDate", @"timeFormat",
            @"colorPreset", @"customHexColor", @"clockOpacity", @"shadowStrength",
            @"contourEnabled", @"contourStrength", @"contourGap",
            @"universalDepthEnabled", @"depthOpacity", @"depthSensitivity", @"depthFeather",
            @"layerPriority", @"useCustomWallpaperImage",
            @"hideLockScreenNotifications", @"hideNoNotificationsText",
            @"pixelControlCenterEnabled", @"shadeTheme", @"shadeBackdrop", @"shadeShowQuickRow", @"pixelPasscodeEnabled",
            @"duoTiltEnabled", @"duoHingeMode", @"duoIntensity", @"duoFrostStrength", @"duoGlassSheen", @"duoUnfoldOnWake"
        ];
        for (NSString *k in keys) {
            CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, (__bridge CFStringRef)kCDPrefsDomain);
        }
        CFPreferencesAppSynchronize((__bridge CFStringRef)kCDPrefsDomain);
        [[NSFileManager defaultManager] removeItemAtPath:kCDCustomWallpaperPath error:nil];
        [[CDPrefs sharedPrefs] reload];
        [self _loadPreviewAssetsForceRescan:YES];
        [self _syncControlsFromPrefs];
        [self _scrollCarouselToStyle:[CDPrefs sharedPrefs].clockStyle animated:YES];
        [self _refreshPreviewCards];

        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             (__bridge CFStringRef)kCDPrefsRescanWallpaperNotification,
                                             NULL, NULL, YES);
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
