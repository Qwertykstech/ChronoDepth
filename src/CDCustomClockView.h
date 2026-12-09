#import <UIKit/UIKit.h>

@class CDWallpaperAnalysisResult;

@interface CDCustomClockView : UIView

@property (nonatomic, strong) CDWallpaperAnalysisResult *analysisResult;
/// Set to -1 (default) to use prefs.clockStyle, or 0..3 to preview a specific style in Settings carousel.
@property (nonatomic, assign) NSInteger overrideClockStyle;
/// Set to YES inside scaled Settings phone mockup so vertical spacing scales proportionally to bounds height.
@property (nonatomic, assign) BOOL previewMode;

- (void)reloadConfiguration;
- (void)updateTimeNow;

@end
