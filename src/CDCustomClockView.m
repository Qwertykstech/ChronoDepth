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

static void CDPaintPathInRect(CGContextRef ctx,
                              CGPathRef path,
                              CGRect pathBounds,
                              CGRect targetRect,
                              UIColor *tintColor,
                              CDMaterialStyle material,
                              CGFloat opacity,
                              CGFloat shadowStrength) {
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
                                    CGSizeMake(0.0, 4.0),
                                    14.0 * shadowStrength + 4.0,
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
            (__bridge id)[UIColor colorWithRed:topR green:topG blue:topB alpha:0.86 * opacity].CGColor,
            (__bridge id)[UIColor colorWithRed:r    green:g    blue:b    alpha:0.46 * opacity].CGColor,
            (__bridge id)[UIColor colorWithRed:r    green:g    blue:b    alpha:0.30 * opacity].CGColor,
            (__bridge id)[UIColor colorWithRed:topR green:topG blue:topB alpha:0.64 * opacity].CGColor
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
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.32 * opacity].CGColor,
            (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor
        ];
        CGFloat sheenLocs[3] = { 0.0, 0.5, 1.0 };
        CGGradientRef sheenGrad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)sheenColors, sheenLocs);
        if (sheenGrad) {
            CGPoint p1 = CGPointMake(CGRectGetMinX(targetRect), CGRectGetMinY(targetRect) + targetRect.size.height * 0.15);
            CGPoint p2 = CGPointMake(CGRectGetMaxX(targetRect), CGRectGetMinY(targetRect) + targetRect.size.height * 0.55);
            CGContextDrawLinearGradient(ctx, sheenGrad, p1, p2, 0);
            CGGradientRelease(sheenGrad);
        }
        CGColorSpaceRelease(cs);
        CGContextRestoreGState(ctx);

        CGContextAddPath(ctx, fittedPath);
        CGContextSetLineWidth(ctx, 1.35);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithRed:topR green:topG blue:topB alpha:0.68 * opacity].CGColor);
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

/// Samples the true top edge of the detected object across [minX .. maxX] in view coordinates.
/// Returns YES if an object exists beneath this horizontal span, or NO if the span is pure open background.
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

    // Require at least 25% of columns in this digit's span to hit the object (ignores 1px fringe touches)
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

/// Average normalized open-background depth (0..1) in a horizontal fraction range [x0 .. x1].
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

#pragma mark - Drawing Layouts (ALL 4 Styles Background & Object Aware!)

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

/// Style 0 (iOS 26 Tall) & Style 1 (One UI Adaptive Object Contour)
- (void)_drawSegmentedRowInContext:(CGContextRef)ctx
                          adaptive:(BOOL)isAdaptiveStyle
                             prefs:(CDPrefs *)prefs
                             color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat H = CGRectGetHeight(self.bounds);
    CGFloat safeTop = MAX(28.0, self.safeAreaInsets.top + 8.0);

    CDWallpaperAnalysisResult *res = self.analysisResult;
    BOOL hasSubject = res.hasValidSubject;
    BOOL useContour = prefs.contourEnabled && (prefs.contourStrength > 0.01);

    CGFloat topY = safeTop + (isAdaptiveStyle ? 12.0 : 8.0) + prefs.offsetY;
    CGFloat dateHeight = 0.0;

    if (prefs.showDate && self.currentDateString.length > 0) {
        dateHeight = 26.0;
        CGFloat dateMargin = isAdaptiveStyle ? 28.0 : 20.0;
        NSTextAlignment align = isAdaptiveStyle ? NSTextAlignmentLeft : NSTextAlignmentCenter;
        CGRect dateRect = CGRectMake(dateMargin + prefs.offsetX, topY, W - dateMargin * 2.0, dateHeight);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:align
                     fontSize:(isAdaptiveStyle ? 19.0 : 18.0)
                        color:clockColor
                      opacity:prefs.clockOpacity
               shadowStrength:prefs.shadowStrength];
        topY += dateHeight + 8.0;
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

    BOOL rounded = isAdaptiveStyle;
    UIFont *font = CDMakeClockFont(140.0, prefs.fontWeight, rounded);

    CGPathRef paths[5] = { NULL, NULL, NULL, NULL, NULL };
    CGRect pBounds[5];
    CGFloat totalNaturalWidth = 0.0;

    for (int i = 0; i < 5; i++) {
        paths[i] = CDCreateNormalizedVectorPathForString(glyphChars[i], font, &pBounds[i]);
        CGFloat slotW = pBounds[i].size.width;
        if (i == 2) slotW = MAX(slotW, 18.0);
        else slotW = MAX(slotW, 42.0);
        totalNaturalWidth += slotW;
    }

    CGFloat sidePadding = isAdaptiveStyle ? 26.0 : 18.0;
    CGFloat maxRowWidth = (W - sidePadding * 2.0) * prefs.clockScale;
    if (isAdaptiveStyle) {
        maxRowWidth *= 0.86;
    }
    CGFloat glyphGap = (isAdaptiveStyle ? 10.0 : 6.0) * prefs.clockScale;
    CGFloat availableForGlyphs = MAX(80.0, maxRowWidth - glyphGap * 4.0);
    CGFloat xScale = availableForGlyphs / MAX(1.0, totalNaturalWidth);

    // Center row (or in Adaptive style, gently align toward the object's top crown so digits frame it symmetrically!)
    CGFloat defaultStartX = isAdaptiveStyle ? sidePadding : (W - maxRowWidth) * 0.5;
    if (isAdaptiveStyle && hasSubject && useContour) {
        CGFloat crownCenterX = res.subjectCenterX * W;
        CGFloat centeredOverCrown = crownCenterX - maxRowWidth * 0.5;
        centeredOverCrown = MAX(18.0, MIN(W - maxRowWidth - 18.0, centeredOverCrown));
        defaultStartX = defaultStartX * (1.0 - 0.65 * prefs.contourStrength) + centeredOverCrown * (0.65 * prefs.contourStrength);
    }
    CGFloat startX = defaultStartX + prefs.offsetX;

    // Base digit height respects the true open background space above the object
    CGFloat baseDigitH = (isAdaptiveStyle ? 108.0 : 118.0) * prefs.clockScale * prefs.clockHeight;
    if (hasSubject) {
        CGFloat openBgH = MAX(72.0, (res.openBackgroundBottomY * H) - topY);
        // Keep uncontoured height balanced relative to the background space instead of blindly filling the whole screen
        CGFloat bgAwareCap = openBgH + 85.0 * prefs.clockScale;
        if (baseDigitH > bgAwareCap && useContour) {
            baseDigitH = baseDigitH * 0.45 + bgAwareCap * 0.55;
        }
    }

    CGFloat minDigitH = MAX(52.0, MIN(76.0, baseDigitH * 0.42));
    CGFloat maxDigitH = MIN(H * 0.48, baseDigitH * 1.28);

    // Precompute X spans for each of the 5 slots
    CGFloat slotX[5], slotW[5];
    CGFloat cursorX = startX;
    for (int i = 0; i < 5; i++) {
        CGFloat natW = (i == 2) ? MAX(pBounds[i].size.width, 18.0) : MAX(pBounds[i].size.width, 42.0);
        slotW[i] = natW * xScale;
        slotX[i] = cursorX;
        cursorX += slotW[i] + glyphGap;
    }

    // Determine per-digit height using the TRUE background vs object contour!
    CGFloat targetH[5];
    CGFloat subjectCrownY = hasSubject ? (res.subjectTopMinY * H) : (topY + baseDigitH);

    for (int i = 0; i < 5; i++) {
        CGFloat desiredH = baseDigitH;

        if (useContour && hasSubject) {
            CGFloat objectTopY = 0.0;
            BOOL overObject = [self _sampleObjectTopYForSpanMinX:slotX[i] maxX:(slotX[i] + slotW[i]) outY:&objectTopY];

            if (overObject) {
                // Digit sits ABOVE an object: end cleanly along the object's top contour (adjusted by contourGap)
                CGFloat contourBottomY = objectTopY - prefs.contourGap;
                CGFloat contourH = contourBottomY - topY;
                if (contourH < minDigitH) contourH = minDigitH;
                if (contourH > maxDigitH) contourH = maxDigitH;
                desiredH = baseDigitH * (1.0 - prefs.contourStrength) + contourH * prefs.contourStrength;
            } else {
                // Digit sits in PURE OPEN BACKGROUND beside the object (like left '1' & right '3' on Spider-Man!):
                // Gracefully extend downward along the side of the object to frame it cleanly!
                CGFloat frameBottomY = subjectCrownY + (isAdaptiveStyle ? 88.0 : 54.0) * prefs.clockScale;
                CGFloat frameH = MAX(minDigitH, MIN(maxDigitH, frameBottomY - topY));
                desiredH = baseDigitH * (1.0 - prefs.contourStrength) + frameH * prefs.contourStrength;
            }
        } else if (useContour && isAdaptiveStyle) {
            CGFloat archFactors[5] = { 1.15, 0.88, 0.72, 0.88, 1.12 };
            CGFloat archH = baseDigitH * archFactors[i];
            desiredH = baseDigitH * (1.0 - prefs.contourStrength) + archH * prefs.contourStrength;
        }

        targetH[i] = desiredH;
    }

    // Draw each vector glyph cleanly
    for (int i = 0; i < 5; i++) {
        if (!paths[i]) continue;

        CGFloat drawW = pBounds[i].size.width * xScale;
        CGFloat drawX = slotX[i] + (slotW[i] - drawW) * 0.5;
        CGFloat drawH = targetH[i];
        CGFloat drawY = topY;

        if (i == 2) {
            // Keep colon neatly inside the open background between H2 and M1
            CGFloat avgNeighborH = MIN(targetH[1], targetH[3]);
            drawH = MIN(avgNeighborH * 0.52, 72.0 * prefs.clockScale);
            drawY = topY + (avgNeighborH - drawH) * 0.45;
        }

        CGRect targetRect = CGRectMake(drawX, drawY, drawW, drawH);
        CDPaintPathInRect(ctx,
                          paths[i],
                          pBounds[i],
                          targetRect,
                          clockColor,
                          prefs.materialStyle,
                          prefs.clockOpacity,
                          prefs.shadowStrength);
        CGPathRelease(paths[i]);
    }
}

/// Style 2: Google Pixel Stacked 2-Line Clock — automatically places inside open background away from objects!
- (void)_drawPixelStackedInContext:(CGContextRef)ctx prefs:(CDPrefs *)prefs color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat H = CGRectGetHeight(self.bounds);
    CGFloat safeTop = MAX(28.0, self.safeAreaInsets.top + 8.0);

    CDWallpaperAnalysisResult *res = self.analysisResult;
    BOOL hasSubject = res.hasValidSubject;

    if (prefs.showDate && self.currentDateString.length > 0) {
        CGRect dateRect = CGRectMake(24.0, safeTop + 6.0, W - 48.0, 24.0);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:NSTextAlignmentLeft
                     fontSize:16.0
                        color:[UIColor whiteColor]
                      opacity:prefs.clockOpacity
               shadowStrength:prefs.shadowStrength];
    }

    CGFloat weight = MAX(0.15, prefs.fontWeight);
    UIFont *font = CDMakeClockFont(150.0, weight, YES);

    CGRect hBounds = CGRectZero, mBounds = CGRectZero;
    CGPathRef hPath = CDCreateNormalizedVectorPathForString(self.currentHourString, font, &hBounds);
    CGPathRef mPath = CDCreateNormalizedVectorPathForString(self.currentMinuteString, font, &mBounds);

    CGFloat scale = prefs.clockScale * (W / 390.0);
    CGFloat stretchY = MAX(0.75, MIN(1.55, prefs.clockHeight * 0.62));

    CGFloat hW = hBounds.size.width * scale;
    CGFloat hH = hBounds.size.height * scale * stretchY;
    CGFloat mW = mBounds.size.width * scale;
    CGFloat mH = mBounds.size.height * scale * stretchY;
    CGFloat lineGap = 14.0 * scale;
    CGFloat totalH = hH + lineGap + mH;

    // Default centered position
    CGFloat centerX = W * 0.5;
    CGFloat startY = H * 0.18;

    // Background-aware auto-placement: nest cleanly into the largest open background zone!
    if (hasSubject && prefs.contourEnabled && prefs.contourStrength > 0.01) {
        CGRect bg = res.bestBackgroundRect;
        CGFloat bgMidX = CGRectGetMidX(bg) * W;
        CGFloat bgMinY = MAX(safeTop + 34.0, CGRectGetMinY(bg) * H);
        CGFloat bgMaxY = CGRectGetMaxY(bg) * H - prefs.contourGap;
        CGFloat availH = MAX(120.0, bgMaxY - bgMinY);

        // Gently shrink if needed so stacked digits fit inside open background without hiding the subject's face
        if (totalH > availH * 1.15) {
            CGFloat fitRatio = MAX(0.62, (availH * 1.15) / totalH);
            CGFloat blendedFit = 1.0 - (1.0 - fitRatio) * prefs.contourStrength;
            hW *= blendedFit; hH *= blendedFit;
            mW *= blendedFit; mH *= blendedFit;
            lineGap *= blendedFit;
            totalH = hH + lineGap + mH;
        }

        CGFloat halfMaxW = MAX(hW, mW) * 0.5 + 18.0;
        bgMidX = MAX(halfMaxW, MIN(W - halfMaxW, bgMidX));
        CGFloat targetY = bgMinY + MAX(0.0, (availH - totalH) * 0.35);

        centerX = centerX * (1.0 - prefs.contourStrength) + bgMidX * prefs.contourStrength;
        startY = startY * (1.0 - prefs.contourStrength) + targetY * prefs.contourStrength;
    }

    startY = MAX(safeTop + 32.0, MIN(H * 0.70 - totalH, startY + prefs.offsetY));
    centerX += prefs.offsetX;

    CGRect hRect = CGRectMake(centerX - hW * 0.5, startY, hW, hH);
    CGRect mRect = CGRectMake(centerX - mW * 0.5, startY + hH + lineGap, mW, mH);

    if (hPath) {
        CDPaintPathInRect(ctx, hPath, hBounds, hRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength);
        CGPathRelease(hPath);
    }
    if (mPath) {
        CDPaintPathInRect(ctx, mPath, mBounds, mRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength);
        CGPathRelease(mPath);
    }
}

/// Style 3: Google Pixel Minimal Clock — automatically picks the cleaner open-background side (left vs right)!
- (void)_drawPixelMinimalInContext:(CGContextRef)ctx prefs:(CDPrefs *)prefs color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat H = CGRectGetHeight(self.bounds);
    CGFloat safeTop = MAX(28.0, self.safeAreaInsets.top + 8.0);

    NSString *timeStr = [NSString stringWithFormat:@"%@:%@", self.currentHourString, self.currentMinuteString];
    CGFloat weight = MAX(0.20, prefs.fontWeight);
    UIFont *font = CDMakeClockFont(72.0, weight, YES);

    CGRect tBounds = CGRectZero;
    CGPathRef tPath = CDCreateNormalizedVectorPathForString(timeStr, font, &tBounds);

    CGFloat scale = prefs.clockScale * (W / 390.0);
    CGFloat stretchY = MAX(0.8, MIN(1.5, prefs.clockHeight * 0.62));

    CGFloat drawW = tBounds.size.width * scale;
    CGFloat drawH = tBounds.size.height * scale * stretchY;

    // Background-aware side selection: prefer top-left, flip to top-right if top-left is blocked by an object!
    BOOL alignRight = NO;
    CGFloat startY = safeTop + 20.0;
    if (self.analysisResult.hasValidSubject && prefs.contourEnabled && prefs.contourStrength > 0.25) {
        CGFloat leftDepth = [self _openBackgroundDepthBetweenNormX0:0.05 x1:0.50];
        CGFloat rightDepth = [self _openBackgroundDepthBetweenNormX0:0.50 x1:0.95];
        if (leftDepth < 0.24 && rightDepth > leftDepth + 0.10) {
            alignRight = YES;
        }
        CGFloat chosenDepthY = (alignRight ? rightDepth : leftDepth) * H - prefs.contourGap;
        CGFloat neededH = drawH + (prefs.showDate ? 34.0 : 0.0);
        if (startY + neededH > chosenDepthY && chosenDepthY > safeTop + 60.0) {
            startY = MAX(safeTop + 6.0, chosenDepthY - neededH);
        }
    }

    CGFloat startX = alignRight ? (W - drawW - 26.0) : 26.0;
    startX += prefs.offsetX;
    startY += prefs.offsetY;

    if (tPath) {
        CGRect tRect = CGRectMake(startX, startY, drawW, drawH);
        CDPaintPathInRect(ctx, tPath, tBounds, tRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength);
        CGPathRelease(tPath);
    }

    if (prefs.showDate && self.currentDateString.length > 0) {
        CGRect dateRect = alignRight
            ? CGRectMake(24.0 + prefs.offsetX, startY + drawH + 12.0, W - 50.0, 26.0)
            : CGRectMake(startX, startY + drawH + 12.0, W - startX - 24.0, 26.0);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:(alignRight ? NSTextAlignmentRight : NSTextAlignmentLeft)
                     fontSize:17.0
                        color:[UIColor whiteColor]
                      opacity:prefs.clockOpacity
               shadowStrength:prefs.shadowStrength];
    }
}

- (void)drawRect:(CGRect)rect {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    if (!prefs.enabled) return;

    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    UIColor *clockColor = [prefs resolvedClockColorWithAdaptiveAccent:self.analysisResult.adaptiveAccentColor];

    switch (prefs.clockStyle) {
        case CDClockStyleAdaptiveContour:
            [self _drawSegmentedRowInContext:ctx adaptive:YES prefs:prefs color:clockColor];
            break;
        case CDClockStylePixelStacked:
            [self _drawPixelStackedInContext:ctx prefs:prefs color:clockColor];
            break;
        case CDClockStylePixelMinimal:
            [self _drawPixelMinimalInContext:ctx prefs:prefs color:clockColor];
            break;
        case CDClockStyleIOS26Tall:
        default:
            [self _drawSegmentedRowInContext:ctx adaptive:NO prefs:prefs color:clockColor];
            break;
    }
}

@end
