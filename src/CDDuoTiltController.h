#import <UIKit/UIKit.h>

@interface CDDuoTiltOverlayView : UIView

/// Optional weak references to the custom clock & foreground depth cutout so tilting drives true 3D spatial parallax.
@property (nonatomic, weak) UIView *targetClockView;
@property (nonatomic, weak) UIView *targetDepthView;

/// Starts 60Hz CoreMotion gyroscope tracking (no-op if duoTiltEnabled == NO).
- (void)startTracking;

/// Stops CoreMotion immediately (zero battery drain when screen is off or unlocked) and resets 3D transforms.
- (void)stopTracking;

/// Plays the signature iPhone Duo unfolding frosted-glass + 3D settle animation on Lock Screen wake.
- (void)playUnfoldSweep;

/// Reloads configuration from CDPrefs (starts/stops tracking if toggled).
- (void)reloadConfiguration;

@end
