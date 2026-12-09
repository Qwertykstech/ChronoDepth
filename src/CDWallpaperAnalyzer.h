#import <UIKit/UIKit.h>

@interface CDWallpaperAnalysisResult : NSObject
@property (nonatomic, strong) UIImage *foregroundCutoutImage;
@property (nonatomic, copy) NSArray<NSNumber *> *contourTopY; // 128 normalized [0..1] object top Y values (1.0 = pure background)
@property (nonatomic, strong) UIColor *adaptiveAccentColor;
@property (nonatomic, assign) BOOL hasValidSubject;
@property (nonatomic, assign) CGFloat subjectTopMinY;         // Highest point of main object [0..1]
@property (nonatomic, assign) CGFloat subjectCenterX;         // Horizontal center of upper object [0..1]
@property (nonatomic, assign) CGFloat openBackgroundBottomY;  // Clean background depth above main object [0..1]
@property (nonatomic, assign) CGRect bestBackgroundRect;      // Largest open background rect in upper area (normalized 0..1)
@end

@interface CDWallpaperAnalyzer : NSObject

@property (nonatomic, strong, readonly) CDWallpaperAnalysisResult *latestResult;
@property (nonatomic, weak) UIView *wallpaperHostView;

+ (instancetype)sharedAnalyzer;

/// Captures current Lock Screen wallpaper (or user-selected image) and computes background vs object map + depth cutout.
- (void)analyzeCurrentWallpaperForce:(BOOL)force
                          completion:(void (^)(CDWallpaperAnalysisResult *result))completion;

/// Invalidates cached wallpaper signature so next analyze runs immediately.
- (void)invalidateCache;

@end
