#import <UIKit/UIKit.h>

@class CDWallpaperAnalysisResult;

@interface CDCustomClockView : UIView

@property (nonatomic, strong, nullable) CDWallpaperAnalysisResult *analysisResult;

- (void)reloadConfiguration;
- (void)updateTimeNow;

@end
