#import <UIKit/UIKit.h>

@interface CDPixelShadeView : UIView

/// Callback invoked after the dismiss animation completes (to tell SBControlCenterController to dismiss).
@property (nonatomic, copy) void (^onRequestDismiss)(void);

/// Refreshes theme colors, live clock/date, battery, brightness, toggles, and Now Playing media card.
- (void)refreshState;

/// Plays the staggered Android 16 Expressive spring-cascade entrance animation.
- (void)playOpenAnimation;

/// Smoothly animates the shade away and then invokes onRequestDismiss.
- (void)dismissAnimated;

@end
