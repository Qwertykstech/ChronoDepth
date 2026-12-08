#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

FOUNDATION_EXTERN NSString *const kCDPrefsDomain;
FOUNDATION_EXTERN NSString *const kCDPrefsReloadNotification;
FOUNDATION_EXTERN NSString *const kCDPrefsDidChangeLocalNotification;

typedef NS_ENUM(NSInteger, CDStretchAnchor) {
    CDStretchAnchorTop = 0,    // Stretches downward like iOS 26
    CDStretchAnchorCenter = 1, // Stretches symmetrically from center
    CDStretchAnchorBottom = 2  // Stretches upward
};

typedef NS_ENUM(NSInteger, CDDepthMode) {
    CDDepthModeSystem = 0,       // Keep iOS default behavior
    CDDepthModeForceEnable = 1,  // Force depth effect enabled
    CDDepthModeForceDisable = 2  // Force depth effect disabled
};

typedef NS_ENUM(NSInteger, CDLayerPriority) {
    CDLayerPriorityAuto = 0,              // System Z ordering
    CDLayerPrioritySubjectAboveClock = 1, // Force depth cutout above clock
    CDLayerPriorityClockAboveSubject = 2  // Force clock above depth cutout
};

@interface CDPrefs : NSObject

@property (nonatomic, assign, readonly) BOOL enabled;

// Clock geometry & stretching
@property (nonatomic, assign, readonly) CGFloat heightScale;
@property (nonatomic, assign, readonly) CGFloat widthScale;
@property (nonatomic, assign, readonly) CGFloat uniformScale;
@property (nonatomic, assign, readonly) CDStretchAnchor stretchAnchor;
@property (nonatomic, assign, readonly) CGFloat offsetX;
@property (nonatomic, assign, readonly) CGFloat offsetY;
@property (nonatomic, assign, readonly) CGFloat rotationDegrees;
@property (nonatomic, assign, readonly) BOOL autoPushWidgets;
@property (nonatomic, assign, readonly) CGFloat widgetOffsetY;

// Depth effect (iOS 16-17)
@property (nonatomic, assign, readonly) CDDepthMode depthMode;
@property (nonatomic, assign, readonly) BOOL bypassDepthLimits;
@property (nonatomic, assign, readonly) CGFloat depthOpacity;
@property (nonatomic, assign, readonly) CDLayerPriority layerPriority;

// Appearance & 3D shadow
@property (nonatomic, assign, readonly) CGFloat clockOpacity;
@property (nonatomic, assign, readonly) BOOL depthShadowEnabled;
@property (nonatomic, assign, readonly) CGFloat shadowOpacity;
@property (nonatomic, assign, readonly) CGFloat shadowRadius;

+ (instancetype)sharedPrefs;
- (void)reload;
- (void)startObservingDarwinNotifications;

- (CGAffineTransform)clockTransformForBounds:(CGRect)bounds;
- (CGFloat)effectiveWidgetOffsetYForClockHeight:(CGFloat)clockHeight;

@end
