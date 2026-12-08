#import <UIKit/UIKit.h>

@class CDWallpaperAnalysisResult;

@interface CDCustomClockView : UIView

@property (nonatomic, strong) CDWallpaperAnalysisResult *analysisResult;

- (void)reloadConfiguration;
- (void)updateTimeNow;

@end
