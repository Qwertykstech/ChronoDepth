#import <UIKit/UIKit.h>

// ============================================================================
// iOS 16–17 CoverSheetKit Clock Views (to hide stock clock completely)
// ============================================================================

@interface CSProminentElementView : UIView
@end

@interface CSProminentTextElementView : CSProminentElementView
@property (nonatomic, strong, readonly) UILabel *textLabel;
@end

@interface CSProminentTimeView : CSProminentTextElementView
- (void)cd_applyHiddenState;
@end

@interface CSProminentDisplayView : UIView
@property (nonatomic, strong) CSProminentTimeView *timeView;
@property (nonatomic, strong) UIView *subtitleView;
@property (nonatomic, strong) UIView *complicationRowView;
- (void)cd_applyHiddenState;
@end

@interface CSProminentDisplayViewController : UIViewController
@end

// ============================================================================
// iOS 15 SpringBoardFoundation Clock Views (to hide stock clock completely)
// ============================================================================

@interface SBFLockScreenDateView : UIView
- (void)cd_applyHiddenState;
@end

@interface SBFLockScreenDateViewController : UIViewController
@end

// ============================================================================
// CoverSheet Container (iOS 15–17) & Native Depth Views
// ============================================================================

@interface CSCoverSheetView : UIView
- (void)cd_ensureStageMounted;
- (void)cd_refreshStageForceScan:(BOOL)forceScan;
- (void)cd_updateClockTime;
- (void)cd_handleLockScreenWake;
- (void)cd_handleLockScreenSleep;
@end

@interface CSCoverSheetViewController : UIViewController
@end

@interface CSWallpaperFloatingLayerContainerView : UIView
- (void)cd_applyNativeDepthSuppression;
@end

@interface PBUIPosterFloatingView : UIView
- (void)cd_applyNativeDepthSuppression;
@end

// ============================================================================
// Lock Screen Notifications & Empty Hint Views (iOS 15–17)
// ============================================================================

@interface NCNotificationListSectionRevealHintView : UIView
- (void)cd_applyHintVisibility;
@end

@interface NCNotificationListView : UIView
- (void)cd_applyNotificationVisibility;
@end

// ============================================================================
// Control Center Overlay (iOS 15–17)
// ============================================================================

@interface CCUIModularControlCenterOverlayViewController : UIViewController
- (void)cd_applyPixelShade;
@end

// ============================================================================
// Lock Screen PIN Passcode Pad (iOS 15–17 TelephonyUI / SpringBoardUIServices)
// ============================================================================

@interface TPNumberPadButton : UIControl
@property (nonatomic, assign) NSInteger character;
@property (nonatomic, strong) UIView *circleView;
@property (nonatomic, strong) CALayer *glyphLayer;
@property (nonatomic, strong) CALayer *highlightedGlyphLayer;
- (void)cd_applyPixelPinStyle;
@end

@interface SBUIPasscodeLockNumberPad : UIView
- (void)cd_applyPixelPadExtras;
@end
