#import <UIKit/UIKit.h>

@interface CDPixelShadeView : UIView

/// Callback invoked when the user taps outside the shade, swipes up, or launches an app.
@property (nonatomic, copy) void (^onRequestDismiss)(void);

/// Refreshes theme colors, live clock/date, battery, brightness, and all toggle states.
- (void)refreshState;

@end
