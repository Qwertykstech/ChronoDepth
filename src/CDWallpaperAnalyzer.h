#import <UIKit/UIKit.h>

@interface CDWallpaperAnalysisResult : NSObject
@property (nonatomic, strong, nullable) UIImage *foregroundCutoutImage;
@property (nonatomic, copy) NSArray<NSNumber *> *contourTopY; // 128 normalized [0..1] top Y values across width
@property (nonatomic, strong) UIColor *adaptiveAccentColor;
@property (nonatomic, assign) BOOL hasValidSubject;
@property (nonatomic, assign) CGFloat subjectTopMinY;         // Highest point of subject [0..1]
@end

@interface CDWallpaperAnalyzer : NSObject

@property (nonatomic, strong, readonly, nullable) CDWallpaperAnalysisResult *latestResult;
@property (nonatomic, weak, nullable) UIView *wallpaperHostView;

+ (instancetype)sharedAnalyzer;

/// Captures current Lock Screen wallpaper (or user-selected image) and computes depth cutout + contour curve on a background queue.
- (void)analyzeCurrentWallpaperForce:(BOOL)force
                          completion:(void (^_Nullable)(CDWallpaperAnalysisResult *result))completion;

/// Invalidates cached wallpaper hash so next analyze runs immediately.
- (void)invalidateCache;

@end
