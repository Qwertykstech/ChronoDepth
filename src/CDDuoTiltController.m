#import "CDDuoTiltController.h"
#import "CDPrefs.h"
#import <CoreMotion/CoreMotion.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

// ============================================================================
// Hardware-Accelerated Gradient Mask View (Official UIKit maskView for UIVisualEffectView!)
// ============================================================================

@interface CDDuoGradientMaskView : UIView
@property (nonatomic, readonly) CAGradientLayer *gradientLayer;
@end

@implementation CDDuoGradientMaskView

+ (Class)layerClass {
    return [CAGradientLayer class];
}

- (CAGradientLayer *)gradientLayer {
    return (CAGradientLayer *)self.layer;
}

@end

// ============================================================================
// iPhone Duo Spatial Unfolding & Tilt Engine
// ============================================================================

@interface CDDuoTiltOverlayView ()
@property (nonatomic, strong) UIVisualEffectView *frostBlurView;
@property (nonatomic, strong) CDDuoGradientMaskView *frostMaskView;
@property (nonatomic, strong) CAGradientLayer *dimmingLayer;
@property (nonatomic, strong) CAGradientLayer *sheenLayer;
@property (nonatomic, strong) CALayer *hingeCreaseLayer;

@property (nonatomic, strong) CMMotionManager *motionManager;
@property (nonatomic, strong) NSOperationQueue *motionQueue;

@property (nonatomic, assign) BOOL tracking;
@property (nonatomic, assign) BOOL hasBaseline;
@property (nonatomic, assign) double baseRoll;
@property (nonatomic, assign) double basePitch;
@property (nonatomic, assign) double smoothRoll;
@property (nonatomic, assign) double smoothPitch;

@property (nonatomic, strong) CADisplayLink *unfoldDisplayLink;
@property (nonatomic, assign) CFTimeInterval unfoldStartTime;
@property (nonatomic, assign) CGFloat unfoldProgress; // 1.0 -> 0.0 during wake sweep
@end

@implementation CDDuoTiltOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        // 1. Live GPU Frosted Glass Blur View with progressive directional gradient mask
        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
        _frostBlurView = [[UIVisualEffectView alloc] initWithEffect:blur];
        _frostBlurView.frame = self.bounds;
        _frostBlurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _frostBlurView.alpha = 0.0;
        _frostBlurView.userInteractionEnabled = NO;

        _frostMaskView = [[CDDuoGradientMaskView alloc] initWithFrame:self.bounds];
        _frostMaskView.gradientLayer.colors = @[
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.35].CGColor,
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor
        ];
        _frostMaskView.gradientLayer.locations = @[ @0.0, @0.55, @1.0 ];
        _frostMaskView.gradientLayer.startPoint = CGPointMake(0.0, 0.5);
        _frostMaskView.gradientLayer.endPoint = CGPointMake(1.0, 0.5);
        _frostBlurView.maskView = _frostMaskView;
        [self addSubview:_frostBlurView];

        // 2. Angle-Dependent Cosine Shadow Attenuation (simulates folding light falloff)
        _dimmingLayer = [CAGradientLayer layer];
        _dimmingLayer.colors = @[
            (__bridge id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
            (__bridge id)[UIColor colorWithWhite:0.0 alpha:0.65].CGColor
        ];
        _dimmingLayer.startPoint = CGPointMake(0.0, 0.5);
        _dimmingLayer.endPoint = CGPointMake(1.0, 0.5);
        _dimmingLayer.opacity = 0.0f;
        [self.layer addSublayer:_dimmingLayer];

        // 3. Refractive Specular Glass Sheen Sweep
        _sheenLayer = [CAGradientLayer layer];
        _sheenLayer.colors = @[
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.28].CGColor,
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor
        ];
        _sheenLayer.locations = @[ @0.25, @0.50, @0.75 ];
        _sheenLayer.startPoint = CGPointMake(0.0, 0.25);
        _sheenLayer.endPoint = CGPointMake(1.0, 0.75);
        _sheenLayer.opacity = 0.0f;
        [self.layer addSublayer:_sheenLayer];

        // 4. Subtle Hinge Spine Highlight Line
        _hingeCreaseLayer = [CALayer layer];
        _hingeCreaseLayer.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.45].CGColor;
        _hingeCreaseLayer.opacity = 0.0f;
        [self.layer addSublayer:_hingeCreaseLayer];

        _motionQueue = [[NSOperationQueue alloc] init];
        _motionQueue.name = @"com.chronodepth.duo.motion";
        _motionQueue.maxConcurrentOperationCount = 1;
    }
    return self;
}

- (void)dealloc {
    [self stopTracking];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.frostBlurView.frame = self.bounds;
    self.frostMaskView.frame = self.bounds;
    self.dimmingLayer.frame = self.bounds;
    self.sheenLayer.frame = self.bounds;
    self.hingeCreaseLayer.frame = CGRectMake(0.0, 0.0, 2.0, CGRectGetHeight(self.bounds));
    [CATransaction commit];
}

#pragma mark - Tracking Lifecycle

- (void)reloadConfiguration {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.enabled && prefs.duoTiltEnabled && self.window != nil) {
        [self startTracking];
    } else {
        [self stopTracking];
    }
}

- (void)startTracking {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled || !prefs.duoTiltEnabled) {
        [self stopTracking];
        return;
    }
    if (self.tracking) return;

    if (!self.motionManager) {
        self.motionManager = [[CMMotionManager alloc] init];
    }
    if (!self.motionManager.isDeviceMotionAvailable) return;

    self.tracking = YES;
    self.hasBaseline = NO;
    self.smoothRoll = 0.0;
    self.smoothPitch = 0.0;
    self.hidden = NO;

    self.motionManager.deviceMotionUpdateInterval = 1.0 / 60.0;

    __weak typeof(self) weakSelf = self;
    [self.motionManager startDeviceMotionUpdatesUsingReferenceFrame:CMAttitudeReferenceFrameXArbitraryZVertical
                                                            toQueue:self.motionQueue
                                                        withHandler:^(CMDeviceMotion *motion, NSError *error) {
        if (!motion || error) return;
        double roll = motion.attitude.roll;
        double pitch = motion.attitude.pitch;

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !s.tracking) return;
            [s _processAttitudeRoll:roll pitch:pitch];
        });
    }];
}

- (void)stopTracking {
    self.tracking = NO;
    [self.unfoldDisplayLink invalidate];
    self.unfoldDisplayLink = nil;
    self.unfoldProgress = 0.0;

    if (self.motionManager.isDeviceMotionActive) {
        [self.motionManager stopDeviceMotionUpdates];
    }

    self.hasBaseline = NO;
    self.smoothRoll = 0.0;
    self.smoothPitch = 0.0;
    [self _resetVisualsAnimated:NO];
}

#pragma mark - Unfold Wake Sweep Animation

- (void)playUnfoldSweep {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled || !prefs.duoTiltEnabled || !prefs.duoUnfoldOnWake) return;

    [self.unfoldDisplayLink invalidate];
    self.unfoldStartTime = CACurrentMediaTime();
    self.unfoldProgress = 1.0;
    self.hidden = NO;

    self.unfoldDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(_tickUnfoldSweep:)];
    [self.unfoldDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)_tickUnfoldSweep:(CADisplayLink *)link {
    CFTimeInterval elapsed = CACurrentMediaTime() - self.unfoldStartTime;
    double duration = 0.58;
    if (elapsed >= duration) {
        self.unfoldProgress = 0.0;
        [self.unfoldDisplayLink invalidate];
        self.unfoldDisplayLink = nil;
        if (!self.tracking) {
            [self _resetVisualsAnimated:NO];
        } else {
            [self _renderEffectWithNormX:0.0 normY:0.0];
        }
        return;
    }

    // Smooth cubic ease-out from folded (1.0) -> unfolded flat (0.0)
    double t = elapsed / duration;
    double easeOut = 1.0 - pow(1.0 - t, 3.0);
    self.unfoldProgress = (CGFloat)(1.0 - easeOut);

    // Combine gentle unfold tilt with current live gyro state
    CGFloat synthX = self.unfoldProgress * 0.85;
    CGFloat synthY = self.unfoldProgress * 0.12;
    [self _renderEffectWithNormX:synthX normY:synthY];
}

#pragma mark - Motion Filtering & Visual Shader Application

static double CDWrapAngleDelta(double delta) {
    while (delta > M_PI) delta -= 2.0 * M_PI;
    while (delta < -M_PI) delta += 2.0 * M_PI;
    return delta;
}

- (void)_processAttitudeRoll:(double)roll pitch:(double)pitch {
    if (!self.hasBaseline) {
        self.baseRoll = roll;
        self.basePitch = pitch;
        self.hasBaseline = YES;
        return;
    }

    double dRoll = CDWrapAngleDelta(roll - self.baseRoll);
    double dPitch = CDWrapAngleDelta(pitch - self.basePitch);

    // Low-pass filter for silky 60Hz response without hand tremor jitter
    self.smoothRoll += (dRoll - self.smoothRoll) * 0.22;
    self.smoothPitch += (dPitch - self.smoothPitch) * 0.20;

    // Gentle auto-recalibration so holding the phone in bed doesn't stay permanently frosted
    self.baseRoll = CDWrapAngleDelta(self.baseRoll + dRoll * 0.012);
    self.basePitch = CDWrapAngleDelta(self.basePitch + dPitch * 0.012);

    // Deadzone for tiny hand micro-movements (< 2.2 degrees stays 100% razor-sharp!)
    double activeRoll = (fabs(self.smoothRoll) < 0.038) ? 0.0 : (self.smoothRoll - (self.smoothRoll > 0 ? 0.038 : -0.038));
    double activePitch = (fabs(self.smoothPitch) < 0.045) ? 0.0 : (self.smoothPitch - (self.smoothPitch > 0 ? 0.045 : -0.045));

    CGFloat normX = (CGFloat)MAX(-1.0, MIN(1.0, activeRoll / 0.48));
    CGFloat normY = (CGFloat)MAX(-1.0, MIN(1.0, activePitch / 0.52));

    // Blend in any active wake unfold sweep
    if (self.unfoldProgress > 0.001) {
        normX = MAX(-1.0, MIN(1.0, normX + self.unfoldProgress * 0.85));
    }

    [self _renderEffectWithNormX:normX normY:normY];
}

- (void)_renderEffectWithNormX:(CGFloat)normX normY:(CGFloat)normY {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled || !prefs.duoTiltEnabled) {
        [self _resetVisualsAnimated:NO];
        return;
    }

    CGFloat intensity = prefs.duoIntensity;
    CGFloat mag = (CGFloat)MIN(1.0, hypot((double)normX, (double)normY) * (double)intensity);
    BOOL isLeftHingeOnly = (prefs.duoHingeMode == CDDuoHingeModeLeftHinge);
    BOOL frostAllowed = (prefs.duoHingeMode != CDDuoHingeModeSpatial3DOnly);

    // Determine hinge side: left edge (0.0 -> 1.0) vs right edge (1.0 -> 0.0)
    BOOL hingeOnLeft = isLeftHingeOnly ? YES : (normX >= 0.0);
    CGPoint startPt = hingeOnLeft ? CGPointMake(0.0, 0.5 - normY * 0.25) : CGPointMake(1.0, 0.5 - normY * 0.25);
    CGPoint endPt   = hingeOnLeft ? CGPointMake(1.0, 0.5 + normY * 0.25) : CGPointMake(0.0, 0.5 + normY * 0.25);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    // 1. Progressive Frosted-Glass Blur Wedge (iPhone Duo signature!)
    if (frostAllowed && prefs.duoFrostStrength > 0.01 && mag > 0.01) {
        self.frostMaskView.gradientLayer.startPoint = startPt;
        self.frostMaskView.gradientLayer.endPoint = endPt;
        // As tilt increases, the frost front advances inward toward the hinge crease!
        CGFloat clearEdge = MAX(0.02, 0.42 - mag * 0.36);
        CGFloat midEdge   = MIN(0.92, clearEdge + 0.36);
        self.frostMaskView.gradientLayer.locations = @[ @(clearEdge), @(midEdge), @1.0 ];
        self.frostBlurView.alpha = MIN(0.96, pow(mag, 1.1) * prefs.duoFrostStrength);
    } else {
        self.frostBlurView.alpha = 0.0;
    }

    // 2. Cosine-Attenuated Fold Shadow Dimming
    self.dimmingLayer.startPoint = startPt;
    self.dimmingLayer.endPoint = endPt;
    CGFloat cosFalloff = (CGFloat)(1.0 - cos((double)mag * 0.75));
    self.dimmingLayer.opacity = (float)MIN(0.45, cosFalloff * 0.95 * (frostAllowed ? 1.0 : 0.45));

    // 3. Refractive Specular Glass Sheen Sweeping Across Screen
    if (prefs.duoGlassSheen > 0.01 && mag > 0.01) {
        CGFloat sheenCenter = MAX(0.10, MIN(0.90, 0.50 - normX * 0.42));
        CGFloat halfBand = 0.24;
        self.sheenLayer.locations = @[
            @(MAX(0.0, sheenCenter - halfBand)),
            @(sheenCenter),
            @(MIN(1.0, sheenCenter + halfBand))
        ];
        self.sheenLayer.opacity = (float)MIN(0.85, mag * prefs.duoGlassSheen);
    } else {
        self.sheenLayer.opacity = 0.0f;
    }

    // 4. Subtle Hinge Spine Edge Highlight
    CGFloat hingeX = hingeOnLeft ? 0.0 : (CGRectGetWidth(self.bounds) - 2.0);
    self.hingeCreaseLayer.frame = CGRectMake(hingeX, 0.0, 2.0, CGRectGetHeight(self.bounds));
    self.hingeCreaseLayer.opacity = (float)(mag * 0.24 * prefs.duoGlassSheen);

    [CATransaction commit];

    // 5. Spatial 3D Perspective Reprojection on Custom Clock & Foreground Depth Cutout!
    UIView *clockView = self.targetClockView;
    if (clockView) {
        CATransform3D t = CATransform3DIdentity;
        t.m34 = -1.0 / 850.0;
        CGFloat rotY = -normX * 0.20 * intensity; // ~11.5 deg max perspective fold
        CGFloat rotX =  normY * 0.13 * intensity; // ~7.5 deg pitch
        CGFloat tx   = -normX * 15.0 * intensity;
        CGFloat ty   = -normY * 10.0 * intensity;
        t = CATransform3DTranslate(t, tx, ty, -mag * 18.0 * intensity);
        t = CATransform3DRotate(t, rotY, 0.0, 1.0, 0.0);
        t = CATransform3DRotate(t, rotX, 1.0, 0.0, 0.0);
        clockView.layer.transform = t;
    }

    UIView *depthView = self.targetDepthView;
    if (depthView && !depthView.hidden) {
        // Closer foreground parallax plane moves opposite the background clock for crisp 3D depth separation!
        CATransform3D dt = CATransform3DIdentity;
        dt.m34 = -1.0 / 900.0;
        CGFloat dtx = normX * 11.0 * intensity;
        CGFloat dty = normY * 7.0 * intensity;
        CGFloat overscan = 1.0 + (mag * 0.035 * intensity);
        dt = CATransform3DTranslate(dt, dtx, dty, 0.0);
        dt = CATransform3DScale(dt, overscan, overscan, 1.0);
        depthView.layer.transform = dt;
    }
}

- (void)_resetVisualsAnimated:(BOOL)animated {
    void (^resetBlock)(void) = ^{
        self.frostBlurView.alpha = 0.0;
        self.dimmingLayer.opacity = 0.0f;
        self.sheenLayer.opacity = 0.0f;
        self.hingeCreaseLayer.opacity = 0.0f;
        if (self.targetClockView) {
            self.targetClockView.layer.transform = CATransform3DIdentity;
        }
        if (self.targetDepthView) {
            self.targetDepthView.layer.transform = CATransform3DIdentity;
        }
    };

    if (animated) {
        [UIView animateWithDuration:0.25 animations:resetBlock];
    } else {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        resetBlock();
        [CATransaction commit];
    }
}

@end
