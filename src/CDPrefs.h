#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

FOUNDATION_EXTERN NSString *const kCDPrefsDomain;
FOUNDATION_EXTERN NSString *const kCDPrefsReloadNotification;
FOUNDATION_EXTERN NSString *const kCDPrefsRescanWallpaperNotification;
FOUNDATION_EXTERN NSString *const kCDPrefsDidChangeLocalNotification;
FOUNDATION_EXTERN NSString *const kCDCustomWallpaperPath;

typedef NS_ENUM(NSInteger, CDClockStyle) {
    CDClockStyleIOS26Tall = 0,       // Tall iOS 26 Liquid Glass / Solid stretched clock
    CDClockStyleAdaptiveContour = 1, // One UI / Spider-Man per-digit contour-wrapping clock
    CDClockStylePixelStacked = 2,    // Google Pixel large 2-line stacked rounded clock
    CDClockStylePixelMinimal = 3     // Google Pixel compact top-left rounded clock
};

typedef NS_ENUM(NSInteger, CDMaterialStyle) {
    CDMaterialStyleGlass = 0, // Liquid Glass (translucent gradient + specular rim)
    CDMaterialStyleSolid = 1  // Solid (Monolith)
};

typedef NS_ENUM(NSInteger, CDTimeFormat) {
    CDTimeFormatAuto = 0,
    CDTimeFormat24H = 1,
    CDTimeFormat12H = 2
};

typedef NS_ENUM(NSInteger, CDColorPreset) {
    CDColorPresetWhite = 0,
    CDColorPresetAdaptive = 1,
    CDColorPresetCyan = 2,
    CDColorPresetSkyBlue = 3,
    CDColorPresetLavender = 4,
    CDColorPresetPixelCoral = 5,
    CDColorPresetWarmCream = 6,
    CDColorPresetGold = 7,
    CDColorPresetMint = 8,
    CDColorPresetCustomHex = 9
};

typedef NS_ENUM(NSInteger, CDLayerPriority) {
    CDLayerPrioritySubjectAboveClock = 0, // Depth subject cutout above clock
    CDLayerPriorityClockAboveSubject = 1  // Clock above subject
};

typedef NS_ENUM(NSInteger, CDShadeTheme) {
    CDShadeThemePeach = 0,     // Soft peach pink (Android 15/16 Photo 1)
    CDShadeThemeLavender = 1,  // Periwinkle lavender (Pixel Photo 2)
    CDShadeThemeMint = 2,      // Soft mint green
    CDShadeThemeSand = 3,      // Warm gold sand
    CDShadeThemeSky = 4,       // Soft sky blue
    CDShadeThemeAdaptive = 5   // Material You adaptive from wallpaper
};

typedef NS_ENUM(NSInteger, CDShadeBackdrop) {
    CDShadeBackdropOLED = 0,     // Pure black OLED (Photo 1)
    CDShadeBackdropGraphite = 1, // Deep charcoal graphite (Photo 2)
    CDShadeBackdropGlass = 2     // Translucent dark blur glass
};

typedef NS_ENUM(NSInteger, CDDuoHingeMode) {
    CDDuoHingeModeAutoBidirectional = 0, // Frosts from whichever side tilts away
    CDDuoHingeModeLeftHinge = 1,         // Classic iPhone Duo left book-fold hinge
    CDDuoHingeModeSpatial3DOnly = 2      // Pure 3D perspective + glass sheen without blur
};

@interface CDPrefs : NSObject

@property (nonatomic, assign, readonly) BOOL enabled;

// Custom Clock Style & Geometry
@property (nonatomic, assign, readonly) CDClockStyle clockStyle;
@property (nonatomic, assign, readonly) CDMaterialStyle materialStyle;
@property (nonatomic, assign, readonly) CGFloat fontWeight;      // -0.8 .. +0.8
@property (nonatomic, assign, readonly) CGFloat clockHeight;     // 0.7 .. 2.8
@property (nonatomic, assign, readonly) CGFloat clockScale;      // 0.6 .. 1.6
@property (nonatomic, assign, readonly) CGFloat offsetX;         // -120 .. 120
@property (nonatomic, assign, readonly) CGFloat offsetY;         // -120 .. 220
@property (nonatomic, assign, readonly) BOOL showDate;
@property (nonatomic, assign, readonly) CDTimeFormat timeFormat;

// Color & Appearance
@property (nonatomic, assign, readonly) CDColorPreset colorPreset;
@property (nonatomic, copy, readonly) NSString *customHexColor;
@property (nonatomic, assign, readonly) CGFloat clockOpacity;    // 0.15 .. 1.0
@property (nonatomic, assign, readonly) CGFloat shadowStrength;  // 0.0 .. 1.0

// Object Contouring (Wrapping digits around subject)
@property (nonatomic, assign, readonly) BOOL contourEnabled;
@property (nonatomic, assign, readonly) CGFloat contourStrength; // 0.0 .. 1.0
@property (nonatomic, assign, readonly) CGFloat contourGap;      // -45 .. +45 pt

// Universal Depth Effect (Works on ALL wallpapers, iOS 15-17)
@property (nonatomic, assign, readonly) BOOL universalDepthEnabled;
@property (nonatomic, assign, readonly) CGFloat depthOpacity;     // 0.0 .. 1.0
@property (nonatomic, assign, readonly) CGFloat depthSensitivity; // 0.10 .. 0.90
@property (nonatomic, assign, readonly) CGFloat depthFeather;     // 0.0 .. 6.0
@property (nonatomic, assign, readonly) CDLayerPriority layerPriority;
@property (nonatomic, assign, readonly) BOOL useCustomWallpaperImage;

// Lock Screen Notifications
@property (nonatomic, assign, readonly) BOOL hideLockScreenNotifications;
@property (nonatomic, assign, readonly) BOOL hideNoNotificationsText;

// Pixel Material You Control Center Shade & PIN Pad
@property (nonatomic, assign, readonly) BOOL pixelControlCenterEnabled;
@property (nonatomic, assign, readonly) CDShadeTheme shadeTheme;
@property (nonatomic, assign, readonly) CDShadeBackdrop shadeBackdrop;
@property (nonatomic, assign, readonly) BOOL shadeShowQuickRow;
@property (nonatomic, assign, readonly) BOOL pixelPasscodeEnabled;

// iPhone Duo Unfolding & Tilt Effect (Gyroscope / CoreMotion)
@property (nonatomic, assign, readonly) BOOL duoTiltEnabled;
@property (nonatomic, assign, readonly) CDDuoHingeMode duoHingeMode;
@property (nonatomic, assign, readonly) CGFloat duoIntensity;     // 0.2 .. 1.8
@property (nonatomic, assign, readonly) CGFloat duoFrostStrength; // 0.0 .. 1.0
@property (nonatomic, assign, readonly) CGFloat duoGlassSheen;    // 0.0 .. 1.0
@property (nonatomic, assign, readonly) BOOL duoUnfoldOnWake;

+ (instancetype)sharedPrefs;
- (void)reload;
- (void)startObservingDarwinNotifications;

- (UIColor *)resolvedClockColorWithAdaptiveAccent:(UIColor *)adaptiveColor;
- (UIColor *)resolvedShadeAccentWithAdaptiveAccent:(UIColor *)adaptiveColor;
- (UIColor *)resolvedShadeInactiveTileColor;

@end
