#import "CDCustomClockView.h"
#import "CDPrefs.h"
#import "CDWallpaperAnalyzer.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

@interface CDCustomClockView ()
@property (nonatomic, strong) NSDateFormatter *hour24Formatter;
@property (nonatomic, strong) NSDateFormatter *hour12Formatter;
@property (nonatomic, strong) NSDateFormatter *minuteFormatter;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@property (nonatomic, copy) NSString *currentHourString;
@property (nonatomic, copy) NSString *currentMinuteString;
@property (nonatomic, copy) NSString *currentDateString;
@property (nonatomic, strong) NSTimer *minuteTimer;
@end

@implementation CDCustomClockView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
        self.contentScaleFactor = UIScreen.mainScreen.scale;
        _overrideClockStyle = -1;
        _previewMode = NO;

        _hour24Formatter = [[NSDateFormatter alloc] init];
        _hour24Formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _hour24Formatter.dateFormat = @"HH";

        _hour12Formatter = [[NSDateFormatter alloc] init];
        _hour12Formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _hour12Formatter.dateFormat = @"hh";

        _minuteFormatter = [[NSDateFormatter alloc] init];
        _minuteFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _minuteFormatter.dateFormat = @"mm";

        _dateFormatter = [[NSDateFormatter alloc] init];
        _dateFormatter.locale = [NSLocale autoupdatingCurrentLocale];
        _dateFormatter.dateFormat = @"EEE, d MMM";

        [self updateTimeNow];
    }
    return self;
}

- (void)dealloc {
    [_minuteTimer invalidate];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        [self updateTimeNow];
        [self _scheduleNextMinuteTick];
    } else {
        [self.minuteTimer invalidate];
        self.minuteTimer = nil;
    }
}

- (void)setAnalysisResult:(CDWallpaperAnalysisResult *)analysisResult {
    _analysisResult = analysisResult;
    [self setNeedsDisplay];
}

- (void)setOverrideClockStyle:(NSInteger)overrideClockStyle {
    _overrideClockStyle = overrideClockStyle;
    [self setNeedsDisplay];
}

- (void)reloadConfiguration {
    [self updateTimeNow];
    [self setNeedsDisplay];
}

- (BOOL)_shouldUse24HourFormat {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (prefs.timeFormat == CDTimeFormat24H) return YES;
    if (prefs.timeFormat == CDTimeFormat12H) return NO;

    NSString *fmt = [NSDateFormatter dateFormatFromTemplate:@"j" options:0 locale:[NSLocale autoupdatingCurrentLocale]];
    return (fmt && [fmt rangeOfString:@"a"].location == NSNotFound);
}

- (void)updateTimeNow {
    NSDate *now = [NSDate date];
    BOOL use24 = [self _shouldUse24HourFormat];
    NSString *hStr = use24 ? [self.hour24Formatter stringFromDate:now] : [self.hour12Formatter stringFromDate:now];
    NSString *mStr = [self.minuteFormatter stringFromDate:now];
    NSString *dStr = [self.dateFormatter stringFromDate:now];
    if (dStr.length > 0) {
        dStr = [NSString stringWithFormat:@"%@%@", [[dStr substringToIndex:1] uppercaseString], [dStr substringFromIndex:1]];
    }

    BOOL changed = (![hStr isEqualToString:self.currentHourString] ||
                    ![mStr isEqualToString:self.currentMinuteString] ||
                    ![dStr isEqualToString:self.currentDateString]);

    self.currentHourString = hStr ?: @"12";
    self.currentMinuteString = mStr ?: @"00";
    self.currentDateString = dStr ?: @"";

    if (changed) {
        [self setNeedsDisplay];
    }
}

- (void)_scheduleNextMinuteTick {
    [self.minuteTimer invalidate];
    self.minuteTimer = nil;

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSTimeInterval secsIntoMinute = fmod(now, 60.0);
    NSTimeInterval delay = MAX(1.0, 60.25 - secsIntoMinute);

    __weak typeof(self) weakSelf = self;
    self.minuteTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf updateTimeNow];
        if (strongSelf.window) {
            [strongSelf _scheduleNextMinuteTick];
        }
    }];
}

#pragma mark - Font & Vector Path Helpers

static UIFont *CDMakeClockFont(CGFloat size, CGFloat weightValue, BOOL rounded) {
    UIFontWeight weight = (UIFontWeight)weightValue;
    UIFont *base = [UIFont systemFontOfSize:size weight:weight];
    if (rounded) {
        UIFontDescriptor *desc = [base.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
        if (desc) {
            UIFont *roundedFont = [UIFont fontWithDescriptor:desc size:size];
            if (roundedFont) return roundedFont;
        }
    }
    return base;
}

static CGPathRef CDCreateNormalizedVectorPathForString(NSString *text, UIFont *font, CGRect *outBounds) {
    if (text.length == 0 || !font) {
        if (outBounds) *outBounds = CGRectZero;
        return NULL;
    }

    NSDictionary *attrs = @{ NSFontAttributeName: font };
    NSAttributedString *attrStr = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attrStr);
    if (!line) return NULL;

    CGMutablePathRef combined = CGPathCreateMutable();
    CFArrayRef runs = CTLineGetGlyphRuns(line);
    CFIndex runCount = CFArrayGetCount(runs);

    for (CFIndex r = 0; r < runCount; r++) {
        CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, r);
        CFDictionaryRef runAttrs = CTRunGetAttributes(run);
        CTFontRef runFont = (CTFontRef)CFDictionaryGetValue(runAttrs, kCTFontAttributeName);
        if (!runFont) continue;

        CFIndex glyphCount = CTRunGetGlyphCount(run);
        CGGlyph *glyphs = (CGGlyph *)malloc(sizeof(CGGlyph) * (size_t)glyphCount);
        CGPoint *positions = (CGPoint *)malloc(sizeof(CGPoint) * (size_t)glyphCount);
        if (!glyphs || !positions) {
            free(glyphs);
            free(positions);
            continue;
        }

        CTRunGetGlyphs(run, CFRangeMake(0, 0), glyphs);
        CTRunGetPositions(run, CFRangeMake(0, 0), positions);

        for (CFIndex g = 0; g < glyphCount; g++) {
            CGPathRef glyphPath = CTFontCreatePathForGlyph(runFont, glyphs[g], NULL);
            if (glyphPath) {
                CGAffineTransform t = CGAffineTransformMakeTranslation(positions[g].x, positions[g].y);
                CGPathAddPath(combined, &t, glyphPath);
                CGPathRelease(glyphPath);
            }
        }
        free(glyphs);
        free(positions);
    }
    CFRelease(line);

    CGRect rawBox = CGPathGetPathBoundingBox(combined);
    if (CGRectIsEmpty(rawBox) || CGRectIsNull(rawBox)) {
        CGPathRelease(combined);
        if (outBounds) *outBounds = CGRectZero;
        return NULL;
    }

    CGAffineTransform norm = CGAffineTransformIdentity;
    norm = CGAffineTransformTranslate(norm, -rawBox.origin.x, rawBox.origin.y + rawBox.size.height);
    norm = CGAffineTransformScale(norm, 1.0, -1.0);

    CGPathRef finalPath = CGPathCreateCopyByTransformingPath(combined, &norm);
    CGPathRelease(combined);

    if (outBounds) {
        *outBounds = CGRectMake(0, 0, rawBox.size.width, rawBox.size.height);
    }
    return finalPath;
}

/// Custom One UI tubular pill-shaped stacked colon path (distinctive vertical capsule dots!)
static CGPathRef CDCreatePillColonPath(CGRect *outBounds) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGRect topDot = CGRectMake(0.0, 0.0, 12.0, 22.0);
    CGRect botDot = CGRectMake(0.0, 34.0, 12.0, 22.0);
    CGPathAddRoundedRect(path, NULL, topDot, 6.0, 6.0);
    CGPathAddRoundedRect(path, NULL, botDot, 6.0, 6.0);
    if (outBounds) *outBounds = CGRectMake(0.0, 0.0, 12.0, 56.0);
    return path;
}

static void CDPaintPathInRect(CGContextRef ctx,
                              CGPathRef path,
                              CGRect pathBounds,
                              CGRect targetRect,
                              UIColor *tintColor,
                              CDMaterialStyle material,
                              CGFloat opacity,
                              CGFloat shadowStrength,
                              CGFloat uiScale) {
    if (!path || pathBounds.size.width <= 0.1 || pathBounds.size.height <= 0.1 ||
        targetRect.size.width <= 0.1 || targetRect.size.height <= 0.1) {
        return;
    }

    CGFloat sx = targetRect.size.width / pathBounds.size.width;
    CGFloat sy = targetRect.size.height / pathBounds.size.height;

    CGAffineTransform fit = CGAffineTransformMakeTranslation(targetRect.origin.x, targetRect.origin.y);
    fit = CGAffineTransformScale(fit, sx, sy);
    CGPathRef fittedPath = CGPathCreateCopyByTransformingPath(path, &fit);
    if (!fittedPath) return;

    CGFloat r = 1, g = 1, b = 1, a = 1;
    [tintColor getRed:&r green:&g blue:&b alpha:&a];

    CGContextSaveGState(ctx);

    if (shadowStrength > 0.01) {
        CGContextSetShadowWithColor(ctx,
                                    CGSizeMake(0.0, 3.5 * uiScale),
                                    (12.0 * shadowStrength + 3.0) * uiScale,
                                    [[UIColor blackColor] colorWithAlphaComponent:0.45 * shadowStrength].CGColor);
    }

    if (material == CDMaterialStyleGlass) {
        CGContextAddPath(ctx, fittedPath);
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:r green:g blue:b alpha:0.22 * opacity].CGColor);
        CGContextFillPath(ctx);

        CGContextSetShadowWithColor(ctx, CGSizeZero, 0.0, NULL);

        CGContextSaveGState(ctx);
        CGContextAddPath(ctx, fittedPath);
        CGContextClip(ctx);

        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat topR = r * 0.45 + 0.55;
        CGFloat topG = g * 0.45 + 0.55;
        CGFloat topB = b * 0.45 + 0.55;

        NSArray *colors = @[
            (__bridge id)[UIColor colorWithRed:topR green:topG blue:topB alpha:0.88 * opacity].CGColor,
            (__bridge id)[UIColor colorWithRed:r    green:g    blue:b    alpha:0.45 * opacity].CGColor,
            (__bridge id)[UIColor colorWithRed:r    green:g    blue:b    alpha:0.28 * opacity].CGColor,
            (__bridge id)[UIColor colorWithRed:topR green:topG blue:topB alpha:0.65 * opacity].CGColor
        ];
        CGFloat locs[4] = { 0.0, 0.28, 0.72, 1.0 };
        CGGradientRef grad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)colors, locs);
        if (grad) {
            CGPoint startPt = CGPointMake(CGRectGetMidX(targetRect), CGRectGetMinY(targetRect));
            CGPoint endPt = CGPointMake(CGRectGetMidX(targetRect), CGRectGetMaxY(targetRect));
            CGContextDrawLinearGradient(ctx, grad, startPt, endPt, 0);
            CGGradientRelease(grad);
        }

        NSArray *sheenColors = @[
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.34 * opacity].CGColor,
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor
        ];
        CGFloat sheenLocs[3] = { 0.0, 0.5, 1.0 };
        CGGradientRef sheenGrad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)sheenColors, sheenLocs);
        if (sheenGrad) {
            CGPoint p1 = CGPointMake(CGRectGetMinX(targetRect), CGRectGetMinY(targetRect) + targetRect.size.height * 0.14);
            CGPoint p2 = CGPointMake(CGRectGetMaxX(targetRect), CGRectGetMinY(targetRect) + targetRect.size.height * 0.56);
            CGContextDrawLinearGradient(ctx, sheenGrad, p1, p2, 0);
            CGGradientRelease(sheenGrad);
        }
        CGColorSpaceRelease(cs);
        CGContextRestoreGState(ctx);

        CGContextAddPath(ctx, fittedPath);
        CGContextSetLineWidth(ctx, MAX(0.7, 1.35 * uiScale));
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithRed:topR green:topG blue:topB alpha:0.70 * opacity].CGColor);
        CGContextStrokePath(ctx);
    } else {
        CGContextAddPath(ctx, fittedPath);
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:r green:g blue:b alpha:opacity].CGColor);
        CGContextFillPath(ctx);
    }

    CGContextRestoreGState(ctx);
    CGPathRelease(fittedPath);
}

#pragma mark - Background vs Object Geometry Sampling

- (BOOL)_sampleObjectTopYForSpanMinX:(CGFloat)minX maxX:(CGFloat)maxX outY:(CGFloat *)outY {
    CDWallpaperAnalysisResult *res = self.analysisResult;
    if (!res || !res.hasValidSubject || res.contourTopY.count == 0) {
        return NO;
    }

    CGFloat viewW = CGRectGetWidth(self.bounds);
    CGFloat viewH = CGRectGetHeight(self.bounds);
    if (viewW <= 1.0 || viewH <= 1.0) return NO;

    NSUInteger count = res.contourTopY.count;
    NSInteger idxStart = (NSInteger)floor((minX / viewW) * (CGFloat)count);
    NSInteger idxEnd = (NSInteger)ceil((maxX / viewW) * (CGFloat)count);
    if (idxStart < 0) idxStart = 0;
    if (idxEnd >= (NSInteger)count) idxEnd = (NSInteger)count - 1;
    if (idxEnd < idxStart) idxEnd = idxStart;

    NSInteger hitCount = 0;
    NSInteger spanLen = idxEnd - idxStart + 1;
    CGFloat minNormY = 1.0;

    for (NSInteger i = idxStart; i <= idxEnd; i++) {
        CGFloat y = (CGFloat)[res.contourTopY[(NSUInteger)i] doubleValue];
        if (y < 0.92) {
            hitCount++;
            if (y < minNormY) minNormY = y;
        }
    }

    if (hitCount < MAX(1, spanLen / 4) || minNormY >= 0.92) {
        return NO;
    }
    if (outY) *outY = minNormY * viewH;
    return YES;
}

- (CGFloat)_openBackgroundDepthBetweenNormX0:(CGFloat)x0 x1:(CGFloat)x1 {
    CDWallpaperAnalysisResult *res = self.analysisResult;
    if (!res || !res.hasValidSubject || res.contourTopY.count == 0) return 0.55;

    NSUInteger count = res.contourTopY.count;
    NSInteger i0 = MAX(0, (NSInteger)floor(x0 * count));
    NSInteger i1 = MIN((NSInteger)count - 1, (NSInteger)ceil(x1 * count));
    if (i1 < i0) return 0.55;

    double sum = 0.0;
    NSInteger n = 0;
    for (NSInteger i = i0; i <= i1; i++) {
        double y = [res.contourTopY[(NSUInteger)i] doubleValue];
        sum += MIN(0.75, y);
        n++;
    }
    return (n > 0) ? (CGFloat)(sum / (double)n) : 0.55;
}

- (CGFloat)_uiScale {
    CGFloat w = CGRectGetWidth(self.bounds);
    return MAX(0.32, w / 390.0);
}

- (CGFloat)_safeTopInset {
    CGFloat H = CGRectGetHeight(self.bounds);
    if (self.previewMode) {
        return MAX(12.0, H * 0.065);
    }
    return MAX(28.0, self.safeAreaInsets.top + 8.0);
}

- (void)_drawDateString:(NSString *)dateText
                 inRect:(CGRect)rect
              alignment:(NSTextAlignment)alignment
               fontSize:(CGFloat)fontSize
                  color:(UIColor *)color
                opacity:(CGFloat)opacity
         shadowStrength:(CGFloat)shadowStrength {
    if (dateText.length == 0) return;

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = alignment;

    NSShadow *shadow = [[NSShadow alloc] init];
    shadow.shadowColor = [[UIColor blackColor] colorWithAlphaComponent:0.35 * MAX(0.3, shadowStrength)];
    shadow.shadowOffset = CGSizeMake(0, 1.5);
    shadow.shadowBlurRadius = 6.0;

    UIFont *dateFont = CDMakeClockFont(fontSize, UIFontWeightSemibold, YES);
    NSDictionary *attrs = @{
        NSFontAttributeName: dateFont,
        NSForegroundColorAttributeName: [color colorWithAlphaComponent:MIN(1.0, opacity * 0.95)],
        NSParagraphStyleAttributeName: ps,
        NSShadowAttributeName: shadow
    };
    [dateText drawInRect:rect withAttributes:attrs];
}

#pragma mark - Style 0: iOS 26 Tall Liquid Glass (Uniform Majestic Edge-to-Edge Digits!)

- (void)_drawIOS26TallInContext:(CGContextRef)ctx prefs:(CDPrefs *)prefs color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat H = CGRectGetHeight(self.bounds);
    CGFloat uiScale = [self _uiScale];
    CGFloat safeTop = [self _safeTopInset];

    CGFloat topY = safeTop + 8.0 * uiScale + prefs.offsetY * uiScale;

    if (prefs.showDate && self.currentDateString.length > 0) {
        CGFloat dateH = 24.0 * uiScale;
        CGRect dateRect = CGRectMake(16.0 * uiScale + prefs.offsetX * uiScale, topY, W - 32.0 * uiScale, dateH);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:NSTextAlignmentCenter
                     fontSize:18.0 * uiScale
                        color:clockColor
                      opacity:prefs.clockOpacity
               shadowStrength:prefs.shadowStrength];
        topY += dateH + 8.0 * uiScale;
    }

    // Crisp geometric SF Pro Display sans (NOT rounded!) — ALL 4 digits uniform majestic height!
    NSString *timeStr = [NSString stringWithFormat:@"%@:%@", self.currentHourString, self.currentMinuteString];
    UIFont *font = CDMakeClockFont(160.0, prefs.fontWeight, NO);

    CGRect tBounds = CGRectZero;
    CGPathRef path = CDCreateNormalizedVectorPathForString(timeStr, font, &tBounds);
    if (!path) return;

    CGFloat targetW = (W - 28.0 * uiScale) * prefs.clockScale;
    CGFloat baseH = 128.0 * uiScale * prefs.clockScale * prefs.clockHeight;

    // Background-aware height cap so uniform iOS 26 clock sits naturally over the horizon/subject
    if (self.analysisResult.hasValidSubject) {
        CGFloat subjectTopY = self.analysisResult.subjectTopMinY * H;
        // Let iOS 26 tall clock overlap just cleanly behind the upper silhouette (for classic iOS 26 depth look!)
        CGFloat naturalDepthBottom = subjectTopY + 75.0 * uiScale;
        CGFloat maxNaturalH = MAX(88.0 * uiScale, naturalDepthBottom - topY);
        if (prefs.contourEnabled && baseH > maxNaturalH) {
            baseH = baseH * (1.0 - 0.55 * prefs.contourStrength) + maxNaturalH * (0.55 * prefs.contourStrength);
        }
    }
    baseH = MIN(H * 0.54, MAX(60.0 * uiScale, baseH));

    CGFloat drawX = (W - targetW) * 0.5 + prefs.offsetX * uiScale;
    CGRect targetRect = CGRectMake(drawX, topY, targetW, baseH);

    CDPaintPathInRect(ctx, path, tBounds, targetRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength, uiScale);
    CGPathRelease(path);
}

#pragma mark - Style 1: One UI Adaptive Object Contour (Tubular Rounded Digits Wrapping Around Subject!)

- (void)_drawOneUIAdaptiveContourInContext:(CGContextRef)ctx prefs:(CDPrefs *)prefs color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat H = CGRectGetHeight(self.bounds);
    CGFloat uiScale = [self _uiScale];
    CGFloat safeTop = [self _safeTopInset];

    CDWallpaperAnalysisResult *res = self.analysisResult;
    BOOL hasSubject = res.hasValidSubject;
    BOOL useContour = prefs.contourEnabled && (prefs.contourStrength > 0.01);

    CGFloat sideMargin = 26.0 * uiScale;
    CGFloat topY = safeTop + 14.0 * uiScale + prefs.offsetY * uiScale;

    // Distinctive One UI compact top-left date
    if (prefs.showDate && self.currentDateString.length > 0) {
        CGFloat dateH = 24.0 * uiScale;
        CGRect dateRect = CGRectMake(sideMargin + prefs.offsetX * uiScale, topY, W - sideMargin * 2.0, dateH);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:NSTextAlignmentLeft
                     fontSize:19.0 * uiScale
                        color:clockColor
                      opacity:prefs.clockOpacity
               shadowStrength:prefs.shadowStrength];
        topY += dateH + 10.0 * uiScale;
    }

    NSString *hStr = self.currentHourString.length == 2 ? self.currentHourString : @"12";
    NSString *mStr = self.currentMinuteString.length == 2 ? self.currentMinuteString : @"00";
    NSArray<NSString *> *glyphChars = @[
        [hStr substringWithRange:NSMakeRange(0, 1)],
        [hStr substringWithRange:NSMakeRange(1, 1)],
        @":",
        [mStr substringWithRange:NSMakeRange(0, 1)],
        [mStr substringWithRange:NSMakeRange(1, 1)]
    ];

    // Distinctive sleek condensed rounded monoline typography (Spider-Man / One UI 8 style!)
    CGFloat sleekWeight = MAX(-0.65, MIN(0.45, prefs.fontWeight - 0.18));
    UIFont *font = CDMakeClockFont(140.0, sleekWeight, YES);

    CGPathRef paths[5] = { NULL, NULL, NULL, NULL, NULL };
    CGRect pBounds[5];
    CGFloat totalNaturalWidth = 0.0;

    for (int i = 0; i < 5; i++) {
        if (i == 2) {
            paths[i] = CDCreatePillColonPath(&pBounds[i]);
        } else {
            paths[i] = CDCreateNormalizedVectorPathForString(glyphChars[i], font, &pBounds[i]);
        }
        CGFloat slotW = (i == 2) ? 18.0 : MAX(pBounds[i].size.width * 0.80, 36.0);
        totalNaturalWidth += slotW;
    }

    // Narrower condensed horizontal footprint (~74% of screen width) so digits look genuinely tall & tubular!
    CGFloat maxRowWidth = (W - sideMargin * 2.0) * 0.78 * prefs.clockScale;
    CGFloat glyphGap = 11.0 * uiScale * prefs.clockScale;
    CGFloat availableForGlyphs = MAX(60.0 * uiScale, maxRowWidth - glyphGap * 4.0);
    CGFloat xScale = availableForGlyphs / MAX(1.0, totalNaturalWidth);

    // Horizontally align right over the subject's crown so flanking digits wrap BOTH sides of the object!
    CGFloat startX = sideMargin;
    if (hasSubject && useContour) {
        CGFloat crownX = res.subjectCenterX * W;
        CGFloat alignedX = crownX - maxRowWidth * 0.5;
        alignedX = MAX(18.0 * uiScale, MIN(W - maxRowWidth - 18.0 * uiScale, alignedX));
        startX = startX * (1.0 - 0.75 * prefs.contourStrength) + alignedX * (0.75 * prefs.contourStrength);
    }
    startX += prefs.offsetX * uiScale;

    CGFloat baseDigitH = 104.0 * uiScale * prefs.clockScale * prefs.clockHeight;
    CGFloat minDigitH = MAX(42.0 * uiScale, baseDigitH * 0.34);
    CGFloat maxDigitH = MIN(H * 0.46, baseDigitH * 1.40);

    CGFloat slotX[5], slotW[5];
    CGFloat cursorX = startX;
    for (int i = 0; i < 5; i++) {
        CGFloat natW = (i == 2) ? 18.0 : MAX(pBounds[i].size.width * 0.80, 36.0);
        slotW[i] = natW * xScale;
        slotX[i] = cursorX;
        cursorX += slotW[i] + glyphGap;
    }

    CGFloat targetH[5];
    CGFloat archYOffset[5] = { 0, 0, 0, 0, 0 };
    CGFloat subjectCrownY = hasSubject ? (res.subjectTopMinY * H) : (topY + baseDigitH * 0.75);

    for (int i = 0; i < 5; i++) {
        CGFloat desiredH = baseDigitH;

        if (useContour && hasSubject) {
            CGFloat objectTopY = 0.0;
            BOOL overObject = [self _sampleObjectTopYForSpanMinX:slotX[i] maxX:(slotX[i] + slotW[i]) outY:&objectTopY];

            if (overObject) {
                // Hug directly along the curve of the object's head/top silhouette!
                CGFloat contourBottomY = objectTopY - prefs.contourGap * uiScale;
                CGFloat contourH = contourBottomY - topY;
                if (contourH < minDigitH) contourH = minDigitH;
                if (contourH > maxDigitH) contourH = maxDigitH;
                desiredH = baseDigitH * (1.0 - prefs.contourStrength) + contourH * prefs.contourStrength;
            } else {
                // Open background flank beside the object: stretch dramatically down along the object's side!
                CGFloat flankBottomY = subjectCrownY + 96.0 * uiScale * prefs.clockScale;
                CGFloat flankH = MAX(minDigitH * 1.35, MIN(maxDigitH, flankBottomY - topY));
                desiredH = baseDigitH * (1.0 - prefs.contourStrength) + flankH * prefs.contourStrength;
            }
        } else {
            // Signature Spider-Man / One UI architectural arch silhouette even without a subject
            CGFloat archH[5] = { 1.30, 0.78, 0.56, 0.82, 1.18 };
            desiredH = baseDigitH * (1.0 - prefs.contourStrength) + (baseDigitH * archH[i]) * prefs.contourStrength;
            archYOffset[i] = (i == 0 || i == 4) ? (4.0 * uiScale) : 0.0;
        }

        targetH[i] = desiredH;
    }

    for (int i = 0; i < 5; i++) {
        if (!paths[i]) continue;

        CGFloat drawW = (i == 2) ? MAX(5.0 * uiScale, slotW[i] * 0.60) : (pBounds[i].size.width * 0.78 * xScale);
        CGFloat drawX = slotX[i] + (slotW[i] - drawW) * 0.5;
        CGFloat drawH = targetH[i];
        CGFloat drawY = topY + archYOffset[i];

        if (i == 2) {
            CGFloat minNeighborH = MIN(targetH[1], targetH[3]);
            drawH = MIN(minNeighborH * 0.58, 66.0 * uiScale * prefs.clockScale);
            drawY = topY + (minNeighborH - drawH) * 0.42;
        }

        CGRect targetRect = CGRectMake(drawX, drawY, drawW, drawH);
        CDPaintPathInRect(ctx, paths[i], pBounds[i], targetRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength, uiScale);
        CGPathRelease(paths[i]);
    }
}

#pragma mark - Style 2: Google Pixel Stacked (17 / 45)

- (void)_drawPixelStackedInContext:(CGContextRef)ctx prefs:(CDPrefs *)prefs color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat H = CGRectGetHeight(self.bounds);
    CGFloat uiScale = [self _uiScale];
    CGFloat safeTop = [self _safeTopInset];

    CDWallpaperAnalysisResult *res = self.analysisResult;
    BOOL hasSubject = res.hasValidSubject;

    if (prefs.showDate && self.currentDateString.length > 0) {
        CGRect dateRect = CGRectMake(24.0 * uiScale, safeTop + 6.0 * uiScale, W - 48.0 * uiScale, 22.0 * uiScale);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:NSTextAlignmentLeft
                     fontSize:16.0 * uiScale
                        color:[UIColor whiteColor]
                      opacity:prefs.clockOpacity
               shadowStrength:prefs.shadowStrength];
    }

    CGFloat weight = MAX(0.15, prefs.fontWeight);
    UIFont *font = CDMakeClockFont(150.0, weight, YES);

    CGRect hBounds = CGRectZero, mBounds = CGRectZero;
    CGPathRef hPath = CDCreateNormalizedVectorPathForString(self.currentHourString, font, &hBounds);
    CGPathRef mPath = CDCreateNormalizedVectorPathForString(self.currentMinuteString, font, &mBounds);

    CGFloat scale = prefs.clockScale * uiScale;
    CGFloat stretchY = MAX(0.75, MIN(1.45, prefs.clockHeight * 0.60));

    CGFloat hW = hBounds.size.width * scale;
    CGFloat hH = hBounds.size.height * scale * stretchY;
    CGFloat mW = mBounds.size.width * scale;
    CGFloat mH = mBounds.size.height * scale * stretchY;
    CGFloat lineGap = 14.0 * scale;
    CGFloat totalH = hH + lineGap + mH;

    CGFloat centerX = W * 0.5;
    CGFloat startY = H * 0.18;

    if (hasSubject && prefs.contourEnabled && prefs.contourStrength > 0.01) {
        CGRect bg = res.bestBackgroundRect;
        CGFloat bgMidX = CGRectGetMidX(bg) * W;
        CGFloat bgMinY = MAX(safeTop + 32.0 * uiScale, CGRectGetMinY(bg) * H);
        CGFloat bgMaxY = CGRectGetMaxY(bg) * H - prefs.contourGap * uiScale;
        CGFloat availH = MAX(100.0 * uiScale, bgMaxY - bgMinY);

        if (totalH > availH * 1.12) {
            CGFloat fitRatio = MAX(0.60, (availH * 1.12) / totalH);
            CGFloat blendedFit = 1.0 - (1.0 - fitRatio) * prefs.contourStrength;
            hW *= blendedFit; hH *= blendedFit;
            mW *= blendedFit; mH *= blendedFit;
            lineGap *= blendedFit;
            totalH = hH + lineGap + mH;
        }

        CGFloat halfMaxW = MAX(hW, mW) * 0.5 + 16.0 * uiScale;
        bgMidX = MAX(halfMaxW, MIN(W - halfMaxW, bgMidX));
        CGFloat targetY = bgMinY + MAX(0.0, (availH - totalH) * 0.35);

        centerX = centerX * (1.0 - prefs.contourStrength) + bgMidX * prefs.contourStrength;
        startY = startY * (1.0 - prefs.contourStrength) + targetY * prefs.contourStrength;
    }

    startY = MAX(safeTop + 28.0 * uiScale, MIN(H * 0.72 - totalH, startY + prefs.offsetY * uiScale));
    centerX += prefs.offsetX * uiScale;

    CGRect hRect = CGRectMake(centerX - hW * 0.5, startY, hW, hH);
    CGRect mRect = CGRectMake(centerX - mW * 0.5, startY + hH + lineGap, mW, mH);

    if (hPath) {
        CDPaintPathInRect(ctx, hPath, hBounds, hRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength, uiScale);
        CGPathRelease(hPath);
    }
    if (mPath) {
        CDPaintPathInRect(ctx, mPath, mBounds, mRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength, uiScale);
        CGPathRelease(mPath);
    }
}

#pragma mark - Style 3: Google Pixel Minimal (17:46)

- (void)_drawPixelMinimalInContext:(CGContextRef)ctx prefs:(CDPrefs *)prefs color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat H = CGRectGetHeight(self.bounds);
    CGFloat uiScale = [self _uiScale];
    CGFloat safeTop = [self _safeTopInset];

    NSString *timeStr = [NSString stringWithFormat:@"%@:%@", self.currentHourString, self.currentMinuteString];
    CGFloat weight = MAX(0.20, prefs.fontWeight);
    UIFont *font = CDMakeClockFont(72.0, weight, YES);

    CGRect tBounds = CGRectZero;
    CGPathRef tPath = CDCreateNormalizedVectorPathForString(timeStr, font, &tBounds);

    CGFloat scale = prefs.clockScale * uiScale;
    CGFloat stretchY = MAX(0.8, MIN(1.45, prefs.clockHeight * 0.60));

    CGFloat drawW = tBounds.size.width * scale;
    CGFloat drawH = tBounds.size.height * scale * stretchY;

    BOOL alignRight = NO;
    CGFloat startY = safeTop + 18.0 * uiScale;
    if (self.analysisResult.hasValidSubject && prefs.contourEnabled && prefs.contourStrength > 0.25) {
        CGFloat leftDepth = [self _openBackgroundDepthBetweenNormX0:0.05 x1:0.50];
        CGFloat rightDepth = [self _openBackgroundDepthBetweenNormX0:0.50 x1:0.95];
        if (leftDepth < 0.24 && rightDepth > leftDepth + 0.10) {
            alignRight = YES;
        }
        CGFloat chosenDepthY = (alignRight ? rightDepth : leftDepth) * H - prefs.contourGap * uiScale;
        CGFloat neededH = drawH + (prefs.showDate ? 30.0 * uiScale : 0.0);
        if (startY + neededH > chosenDepthY && chosenDepthY > safeTop + 50.0 * uiScale) {
            startY = MAX(safeTop + 6.0 * uiScale, chosenDepthY - neededH);
        }
    }

    CGFloat startX = alignRight ? (W - drawW - 24.0 * uiScale) : (24.0 * uiScale);
    startX += prefs.offsetX * uiScale;
    startY += prefs.offsetY * uiScale;

    if (tPath) {
        CGRect tRect = CGRectMake(startX, startY, drawW, drawH);
        CDPaintPathInRect(ctx, tPath, tBounds, tRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength, uiScale);
        CGPathRelease(tPath);
    }

    if (prefs.showDate && self.currentDateString.length > 0) {
        CGRect dateRect = alignRight
            ? CGRectMake(24.0 * uiScale + prefs.offsetX * uiScale, startY + drawH + 10.0 * uiScale, W - 48.0 * uiScale, 24.0 * uiScale)
            : CGRectMake(startX, startY + drawH + 10.0 * uiScale, W - startX - 20.0 * uiScale, 24.0 * uiScale);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:(alignRight ? NSTextAlignmentRight : NSTextAlignmentLeft)
                     fontSize:17.0 * uiScale
                        color:[UIColor whiteColor]
                      opacity:prefs.clockOpacity
               shadowStrength:prefs.shadowStrength];
    }
}

- (void)drawRect:(CGRect)rect {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled && !self.previewMode) return;

    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    UIColor *clockColor = [prefs resolvedClockColorWithAdaptiveAccent:self.analysisResult.adaptiveAccentColor];
    CDClockStyle style = (self.overrideClockStyle >= 0) ? (CDClockStyle)self.overrideClockStyle : prefs.clockStyle;

    switch (style) {
        case CDClockStyleAdaptiveContour:
            [self _drawOneUIAdaptiveContourInContext:ctx prefs:prefs color:clockColor];
            break;
        case CDClockStylePixelStacked:
            [self _drawPixelStackedInContext:ctx prefs:prefs color:clockColor];
            break;
        case CDClockStylePixelMinimal:
            [self _drawPixelMinimalInContext:ctx prefs:prefs color:clockColor];
            break;
        case CDClockStyleIOS26Tall:
        default:
            [self _drawIOS26TallInContext:ctx prefs:prefs color:clockColor];
            break;
    }
}

@end
