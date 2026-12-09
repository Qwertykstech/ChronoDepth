#import <UIKit/UIKit.h>

@interface CDPixelShadeView : UIView

/// Callback invoked after the dismiss animation completes (passes animated=NO to avoid double-stutter).
@property (nonatomic, copy) void (^onRequestDismiss)(BOOL systemAnimated);

/// Refreshes theme colors, live clock/date, battery, brightness, toggles, and Now Playing media card.
- (void)refreshState;

/// Plays the staggered Android 16 Expressive spring-cascade entrance animation.
- (void)playOpenAnimation;

/// Plays the smooth reverse-cascade closing animation and then requests Control Center dismiss.
- (void)dismissAnimated;

/// Plays a fast smooth close transition when Control Center is dismissed natively (e.g. Home Bar swipe).
- (void)playQuickCloseAnimation;

/// Cleans up transforms/alpha & pauses battery monitoring after dismissal finishes.
- (void)resetAfterDismiss;

@end
