#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, CDShadeDialogType) {
    CDShadeDialogTypeInternet = 0,   // Photo 1: Интернет (Carrier + Wi-Fi + Connected Card + Networks)
    CDShadeDialogTypeBluetooth = 1,  // Photo 2: Bluetooth (Toggle + Real Paired Devices + Connect)
    CDShadeDialogTypeModes = 2,      // Photo 3: Режимы (DND, Night Shift, Dark Mode, Low Power)
    CDShadeDialogTypeFlashlight = 3, // Flashlight brightness slider 1..4
    CDShadeDialogTypePower = 4       // Power / Respring dialog
};

@interface CDShadeDialogOverlay : UIView

@property (nonatomic, copy) void (^onStateChanged)(void);
@property (nonatomic, copy) void (^onOpenSettingsURL)(NSString *urlString);
@property (nonatomic, copy) void (^onDismissed)(void);

+ (instancetype)presentDialogOfType:(CDShadeDialogType)type
                             inView:(UIView *)hostView
                        accentColor:(UIColor *)accentColor
                         isWarmTone:(BOOL)isWarmTone;

- (void)dismissAnimated;

@end
