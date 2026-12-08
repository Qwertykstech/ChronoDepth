#import <UIKit/UIKit.h>

// ============================================================================
// iOS 16–17 CoverSheetKit / SpringBoardFoundation Clock Views
// ============================================================================

@interface CSProminentElementView : UIView
@end

@interface CSProminentTextElementView : CSProminentElementView
@property (nonatomic, strong, readonly) UILabel *textLabel;
@end

@interface CSProminentTimeView : CSProminentTextElementView
- (void)cd_applyCustomStyle;
@end

@interface CSProminentDisplayView : UIView
@property (nonatomic, strong) CSProminentTimeView *timeView;
@property (nonatomic, strong) UIView *subtitleView;
@property (nonatomic, strong) UIView *complicationRowView;
@property (nonatomic, strong) UIView *complicationSidebarView;
- (void)cd_applyWidgetAndLayerStyle;
@end

@interface CSProminentDisplayViewController : UIViewController
@property (nonatomic, strong, readonly) CSProminentDisplayView *displayView;
- (CSProminentDisplayView *)displayView;
@end

// ============================================================================
// iOS 15 SpringBoardFoundation Lock Screen Clock Views
// ============================================================================

@interface SBUILegibilityLabel : UIView
@end

@interface SBFLockScreenDateView : UIView
- (void)cd_applyCustomStyle;
@end

// ============================================================================
// iOS 16–17 Depth Effect (CoverSheet / PaperBoardUI / PosterKit / PosterBoard)
// ============================================================================

@interface CSWallpaperFloatingLayerContainerView : UIView
- (void)cd_applyDepthLayerStyle;
@end

@interface CSCoverSheetView : UIView
@property (nonatomic, strong) UIView *wallpaperFloatingLayerContainerView;
@property (nonatomic, strong) UIView *dateView;
@end

@interface PBUIPosterFloatingView : UIView
- (void)cd_applyDepthLayerStyle;
@end

@interface PBUIPosterVariantViewController : UIViewController
@property (nonatomic, strong, readonly) UIView *contentContainer;
- (UIView *)floatingView;
@end

@interface PBUIPosterLockViewController : PBUIPosterVariantViewController
@property (nonatomic, assign, getter=isFloatingLayerHidden) BOOL floatingLayerHidden;
- (void)cd_applyDepthStyle;
@end

@interface PRPosterRenderingConfiguration : NSObject
- (BOOL)isDepthEffectDisabled;
@end

@interface PRMutablePosterRenderingConfiguration : PRPosterRenderingConfiguration
- (void)setDepthEffectDisabled:(BOOL)disabled;
@end

@interface PRPosterEnvironmentImpl : NSObject
- (BOOL)isDepthEffectDisabled;
- (BOOL)isDepthEffectDisallowed;
@end

@interface PRUISPosterAppearanceObservingAttachmentProvider : NSObject
- (UIView *)obscurableContentView;
- (UIView *)overlayContentView;
- (UIView *)vibrantObscurableContentView;
@end
