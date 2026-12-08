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
@property (nonatomic, strong, nullable) NSTimer *minuteTimer;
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
    self.minuteTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer * _Nonnull timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf updateTimeNow];
        if (strongSelf.window) {
            [strongSelf _scheduleNextMinuteTick];
        }
    }];
}

#pragma mark - Font Helpers

static UIFont *CDMakeClockFont(CGFloat size, CGFloat weightValue, BOOL rounded) {
    // weightValue in [-0.8 .. +0.8] maps cleanly to UIFontWeightUltraLight .. UIFontWeightBlack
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

/// Builds a CoreGraphics vector CGPathRef for a string (flipped to UIKit top-down coordinates, normalized to origin 0,0).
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

    // Flip Y from CoreText (bottom-up) into UIKit (top-down) and shift origin to (0, 0)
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

/// Renders a vector glyph path inside targetRect with Liquid Glass or Solid material.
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

    // Ambient shadow for depth separation
    if (shadowStrength > 0.01) {
        CGContextSetShadowWithColor(ctx,
                                    CGSizeMake(0.0, 4.0),
                                    14.0 * shadowStrength + 4.0,
                                    [[UIColor blackColor] colorWithAlphaComponent:0.45 * shadowStrength].CGColor);
    }

    if (material == CDMaterialStyleGlass) {
        // 1. Subtle soft base pass (casts shadow smoothly)
        CGContextAddPath(ctx, fittedPath);
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:r green:g blue:b alpha:0.22 * opacity].CGColor);
        CGContextFillPath(ctx);

        // Disable shadow for internal specular gradient layers
        CGContextSetShadowWithColor(ctx, CGSizeZero, 0.0, NULL);

        // 2. Vertical Liquid Glass refractive gradient clipped inside glyph shape
        CGContextSaveGState(ctx);
        CGContextAddPath(ctx, fittedPath);
        CGContextClip(ctx);

        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        // Mix top specular toward bright white for genuine Apple Liquid Glass shimmer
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

        // Diagonal glossy highlight reflection band across the glass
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

        // 3. Crisp glass specular rim stroke
        CGContextAddPath(ctx, fittedPath);
        CGContextSetLineWidth(ctx, 1.35);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithRed:topR green:topG blue:topB alpha:0.68 * opacity].CGColor);
        CGContextStrokePath(ctx);
    } else {
        // Solid (Monolith) fill
        CGContextAddPath(ctx, fittedPath);
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:r green:g blue:b alpha:opacity].CGColor);
        CGContextFillPath(ctx);
    }

    CGContextRestoreGState(ctx);
    CGPathRelease(fittedPath);
}

#pragma mark - Contour Sampling

/// Samples the detected subject top edge (in screen points) across [xStart .. xEnd].
/// Returns YES if a subject edge was found in that horizontal span.
- (BOOL)_sampleSubjectTopYForSpanMinX:(CGFloat)minX maxX:(CGFloat)maxX outY:(CGFloat *)outY {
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

    // Use the highest point (minimum Y) in this digit's span so the digit hugs cleanly over the curve
    CGFloat minNormY = 1.0;
    for (NSInteger i = idxStart; i <= idxEnd; i++) {
        CGFloat y = (CGFloat)[res.contourTopY[(NSUInteger)i] doubleValue];
        if (y < minNormY) minNormY = y;
    }

    if (minNormY >= 0.95) {
        return NO;
    }
    if (outY) *outY = minNormY * viewH;
    return YES;
}

#pragma mark - Drawing Layouts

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

/// Shared per-digit vector renderer for Style 0 (iOS 26 Tall) and Style 1 (Adaptive Contour / One UI)
- (void)_drawSegmentedRowInContext:(CGContextRef)ctx
                          adaptive:(BOOL)isAdaptiveStyle
                             prefs:(CDPrefs *)prefs
                             color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat H = CGRectGetHeight(self.bounds);
    CGFloat safeTop = MAX(48.0, self.safeAreaInsets.top + 8.0);

    CGFloat topY = safeTop + (isAdaptiveStyle ? 16.0 : 10.0) + prefs.offsetY;
    CGFloat dateHeight = 0.0;

    if (prefs.showDate && self.currentDateString.length > 0) {
        dateHeight = 28.0;
        CGFloat dateMargin = isAdaptiveStyle ? 30.0 : 20.0;
        NSTextAlignment align = isAdaptiveStyle ? NSTextAlignmentLeft : NSTextAlignmentCenter;
        CGRect dateRect = CGRectMake(dateMargin + prefs.offsetX, topY, W - dateMargin * 2.0, dateHeight);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:align
                     fontSize:(isAdaptiveStyle ? 20.0 : 19.0)
                        color:clockColor
                      opacity:prefs.clockOpacity
               shadowStrength:prefs.shadowStrength];
        topY += dateHeight + (isAdaptiveStyle ? 10.0 : 8.0);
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

    // Weight & design: Style 0 uses crisp Display sans; Style 1 uses tall Rounded condensed One UI feel
    BOOL rounded = isAdaptiveStyle;
    UIFont *font = CDMakeClockFont(140.0, prefs.fontWeight, rounded);

    CGPathRef paths[5] = { NULL, NULL, NULL, NULL, NULL };
    CGRect pBounds[5];
    CGFloat totalNaturalWidth = 0.0;

    for (int i = 0; i < 5; i++) {
        paths[i] = CDCreateNormalizedVectorPathForString(glyphChars[i], font, &pBounds[i]);
        // Give narrow '1' slightly cleaner slot width while keeping ':' compact
        CGFloat slotW = pBounds[i].size.width;
        if (i == 2) slotW = MAX(slotW, 18.0);
        else slotW = MAX(slotW, 42.0);
        totalNaturalWidth += slotW;
    }

    CGFloat sidePadding = isAdaptiveStyle ? 28.0 : 18.0;
    CGFloat maxRowWidth = (W - sidePadding * 2.0) * prefs.clockScale;
    if (isAdaptiveStyle) {
        // Keep One UI adaptive clock slightly more compact horizontally so digits feel sleek & tall
        maxRowWidth *= 0.86;
    }
    CGFloat glyphGap = (isAdaptiveStyle ? 10.0 : 6.0) * prefs.clockScale;
    CGFloat availableForGlyphs = MAX(80.0, maxRowWidth - glyphGap * 4.0);
    CGFloat xScale = availableForGlyphs / MAX(1.0, totalNaturalWidth);

    CGFloat startX = (isAdaptiveStyle ? sidePadding : (W - maxRowWidth) * 0.5) + prefs.offsetX;
    CGFloat baseDigitH = (isAdaptiveStyle ? 115.0 : 128.0) * prefs.clockScale * prefs.clockHeight;
    CGFloat minDigitH = MAX(56.0, baseDigitH * 0.38);
    CGFloat maxDigitH = MIN(H * 0.56, baseDigitH * 1.45);

    BOOL useContour = prefs.contourEnabled && (prefs.contourStrength > 0.01);

    // Precompute X spans for each of the 5 slots
    CGFloat slotX[5], slotW[5];
    CGFloat cursorX = startX;
    for (int i = 0; i < 5; i++) {
        CGFloat natW = (i == 2) ? MAX(pBounds[i].size.width, 18.0) : MAX(pBounds[i].size.width, 42.0);
        slotW[i] = natW * xScale;
        slotX[i] = cursorX;
        cursorX += slotW[i] + glyphGap;
    }

    // Compute per-digit target height (hugging the wallpaper object contour!)
    CGFloat targetH[5];
    BOOL hasSubject = self.analysisResult.hasValidSubject;

    for (int i = 0; i < 5; i++) {
        CGFloat desiredH = baseDigitH;

        if (useContour && hasSubject) {
            CGFloat subjectY = 0.0;
            BOOL hit = [self _sampleSubjectTopYForSpanMinX:slotX[i] maxX:(slotX[i] + slotW[i]) outY:&subjectY];
            if (hit) {
                // Subject sits under this digit: adapt bottom edge cleanly to subjectY - contourGap!
                CGFloat contourBottomY = subjectY - prefs.contourGap;
                CGFloat contourH = contourBottomY - topY;
                if (contourH < minDigitH) contourH = minDigitH;
                if (contourH > maxDigitH) contourH = maxDigitH;
                desiredH = baseDigitH * (1.0 - prefs.contourStrength) + contourH * prefs.contourStrength;
            } else {
                // Open space beside the object (like left '1' and right '3' around Spider-Man's head!):
                // Gently elongate down alongside the object to frame / contour it!
                CGFloat flankBoost = isAdaptiveStyle ? (1.0 + 0.28 * prefs.contourStrength) : (1.0 + 0.14 * prefs.contourStrength);
                desiredH = MIN(maxDigitH, baseDigitH * flankBoost);
            }
        } else if (useContour && isAdaptiveStyle) {
            // Subtle architectural arch contour fallback when wallpaper has no clear foreground cutout
            CGFloat archFactors[5] = { 1.18, 0.88, 0.72, 0.88, 1.12 };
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
            // Keep colon vertically balanced & proportional instead of over-stretched
            CGFloat avgNeighborH = (targetH[1] + targetH[3]) * 0.5;
            drawH = MIN(avgNeighborH * 0.52, 82.0 * prefs.clockScale);
            drawY = topY + (avgNeighborH - drawH) * 0.44;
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

/// Style 2: Google Pixel Stacked 2-Line Clock (Screenshot 2 left)
- (void)_drawPixelStackedInContext:(CGContextRef)ctx prefs:(CDPrefs *)prefs color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat H = CGRectGetHeight(self.bounds);
    CGFloat safeTop = MAX(48.0, self.safeAreaInsets.top + 8.0);

    if (prefs.showDate && self.currentDateString.length > 0) {
        CGRect dateRect = CGRectMake(26.0, safeTop + 8.0, W - 52.0, 24.0);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:NSTextAlignmentLeft
                     fontSize:16.0
                        color:[UIColor whiteColor]
                      opacity:prefs.clockOpacity
               shadowStrength:prefs.shadowStrength];
    }

    // Playful bold rounded Pixel digits
    CGFloat weight = MAX(0.15, prefs.fontWeight);
    UIFont *font = CDMakeClockFont(160.0, weight, YES);

    CGRect hBounds = CGRectZero, mBounds = CGRectZero;
    CGPathRef hPath = CDCreateNormalizedVectorPathForString(self.currentHourString, font, &hBounds);
    CGPathRef mPath = CDCreateNormalizedVectorPathForString(self.currentMinuteString, font, &mBounds);

    CGFloat scale = prefs.clockScale * (W / 390.0);
    CGFloat stretchY = MAX(0.75, MIN(1.6, prefs.clockHeight * 0.65));

    CGFloat hW = hBounds.size.width * scale;
    CGFloat hH = hBounds.size.height * scale * stretchY;
    CGFloat mW = mBounds.size.width * scale;
    CGFloat mH = mBounds.size.height * scale * stretchY;

    CGFloat lineGap = 16.0 * scale;
    CGFloat totalH = hH + lineGap + mH;
    CGFloat startY = (H * 0.22) + prefs.offsetY;
    if (startY + totalH > H * 0.72) {
        startY = H * 0.72 - totalH;
    }

    CGRect hRect = CGRectMake((W - hW) * 0.5 + prefs.offsetX, startY, hW, hH);
    CGRect mRect = CGRectMake((W - mW) * 0.5 + prefs.offsetX, startY + hH + lineGap, mW, mH);

    if (hPath) {
        CDPaintPathInRect(ctx, hPath, hBounds, hRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength);
        CGPathRelease(hPath);
    }
    if (mPath) {
        CDPaintPathInRect(ctx, mPath, mBounds, mRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength);
        CGPathRelease(mPath);
    }
}

/// Style 3: Google Pixel Minimal Top-Left Clock (Screenshot 2 right)
- (void)_drawPixelMinimalInContext:(CGContextRef)ctx prefs:(CDPrefs *)prefs color:(UIColor *)clockColor {
    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat safeTop = MAX(48.0, self.safeAreaInsets.top + 10.0);

    NSString *timeStr = [NSString stringWithFormat:@"%@:%@", self.currentHourString, self.currentMinuteString];
    CGFloat weight = MAX(0.20, prefs.fontWeight);
    UIFont *font = CDMakeClockFont(74.0, weight, YES);

    CGRect tBounds = CGRectZero;
    CGPathRef tPath = CDCreateNormalizedVectorPathForString(timeStr, font, &tBounds);

    CGFloat scale = prefs.clockScale * (W / 390.0);
    CGFloat stretchY = MAX(0.8, MIN(1.6, prefs.clockHeight * 0.65));

    CGFloat drawW = tBounds.size.width * scale;
    CGFloat drawH = tBounds.size.height * scale * stretchY;
    CGFloat startX = 28.0 + prefs.offsetX;
    CGFloat startY = safeTop + 26.0 + prefs.offsetY;

    if (tPath) {
        CGRect tRect = CGRectMake(startX, startY, drawW, drawH);
        CDPaintPathInRect(ctx, tPath, tBounds, tRect, clockColor, prefs.materialStyle, prefs.clockOpacity, prefs.shadowStrength);
        CGPathRelease(tPath);
    }

    if (prefs.showDate && self.currentDateString.length > 0) {
        CGRect dateRect = CGRectMake(startX, startY + drawH + 14.0, W - startX - 24.0, 26.0);
        [self _drawDateString:self.currentDateString
                       inRect:dateRect
                    alignment:NSTextAlignmentLeft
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
