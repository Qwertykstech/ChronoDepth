#import "CDWallpaperAnalyzer.h"
#import "CDPrefs.h"
#import <Vision/Vision.h>
#import <CoreImage/CoreImage.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <math.h>

@implementation CDWallpaperAnalysisResult
@end

typedef CFArrayRef (*CDCPBitmapCreateImagesFromDataFunc)(CFDataRef cpbitmap, void *arg2, int arg3, void *arg4);
typedef CVPixelBufferRef (*CDGenerateScaledMaskIMP)(id, SEL, NSIndexSet *, VNImageRequestHandler *, NSError **);

@interface CDWallpaperAnalyzer ()
@property (nonatomic, strong, readwrite, nullable) CDWallpaperAnalysisResult *latestResult;
@property (nonatomic, strong) dispatch_queue_t analysisQueue;
@property (nonatomic, strong) CIContext *ciContext;
@property (nonatomic, assign) BOOL isAnalyzing;
@property (nonatomic, copy, nullable) NSString *lastSourceSignature;
@property (nonatomic, assign) CGFloat lastSensitivity;
@property (nonatomic, assign) CGFloat lastFeather;
@end

@implementation CDWallpaperAnalyzer

+ (instancetype)sharedAnalyzer {
    static CDWallpaperAnalyzer *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[CDWallpaperAnalyzer alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _analysisQueue = dispatch_queue_create("com.chronodepth.vision", DISPATCH_QUEUE_SERIAL);
        _ciContext = [CIContext contextWithOptions:@{ kCIContextUseSoftwareRenderer: @NO }];
    }
    return self;
}

- (void)invalidateCache {
    self.lastSourceSignature = nil;
}

#pragma mark - Wallpaper Validation & Aspect-Fill Crop

static BOOL CDImageLooksNonEmpty(UIImage *img) {
    if (!img || !img.CGImage) return NO;
    CGImageRef cg = img.CGImage;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    if (w < 32 || h < 32) return NO;

    // Sample a tiny 8x8 thumbnail to verify it isn't solid transparent or pure black
    uint8_t pixels[8 * 8 * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, 8, 8, 8, 8 * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return YES;
    CGContextDrawImage(ctx, CGRectMake(0, 0, 8, 8), cg);
    CGContextRelease(ctx);

    NSUInteger nonDarkCount = 0;
    for (int i = 0; i < 64; i++) {
        uint8_t r = pixels[i * 4 + 0];
        uint8_t g = pixels[i * 4 + 1];
        uint8_t b = pixels[i * 4 + 2];
        uint8_t a = pixels[i * 4 + 3];
        if (a > 20 && (r + g + b) > 12) {
            nonDarkCount++;
        }
    }
    return nonDarkCount >= 3;
}

static UIImage *CDAspectFillCropImage(UIImage *source, CGSize targetPixelSize) {
    if (!source) return nil;
    CGSize srcSize = source.size;
    if (srcSize.width <= 0 || srcSize.height <= 0 || targetPixelSize.width <= 0 || targetPixelSize.height <= 0) {
        return source;
    }

    CGFloat scaleX = targetPixelSize.width / srcSize.width;
    CGFloat scaleY = targetPixelSize.height / srcSize.height;
    CGFloat scale = MAX(scaleX, scaleY);

    CGFloat drawW = srcSize.width * scale;
    CGFloat drawH = srcSize.height * scale;
    CGFloat drawX = (targetPixelSize.width - drawW) * 0.5;
    CGFloat drawY = (targetPixelSize.height - drawH) * 0.5;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1.0;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:targetPixelSize format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *rendererContext) {
        [source drawInRect:CGRectMake(drawX, drawY, drawW, drawH)];
    }];
}

static UIImage *CDLoadCPBitmapAtPath(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length < 128) return nil;

    static CDCPBitmapCreateImagesFromDataFunc fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/System/Library/PrivateFrameworks/AppSupport.framework/AppSupport", RTLD_LAZY);
        if (handle) {
            fn = (CDCPBitmapCreateImagesFromDataFunc)dlsym(handle, "CPBitmapCreateImagesFromData");
        }
    });
    if (!fn) return nil;

    CFArrayRef images = fn((__bridge CFDataRef)data, NULL, 1, NULL);
    if (!images) return nil;

    UIImage *result = nil;
    if (CFArrayGetCount(images) > 0) {
        CGImageRef cgImg = (CGImageRef)CFArrayGetValueAtIndex(images, 0);
        if (cgImg) {
            result = [UIImage imageWithCGImage:cgImg];
        }
    }
    CFRelease(images);
    return result;
}

static UIImage *CDFindNewestPosterBoardImage(NSString **outSig) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *searchRoots = [NSMutableArray array];

    // Check common PosterBoard & SpringBoard wallpaper directories
    NSString *pbLib = @"/var/mobile/Library/PosterBoard";
    if ([fm fileExistsAtPath:pbLib]) {
        [searchRoots addObject:pbLib];
    }

    NSString *containersRoot = @"/var/mobile/Containers/Data/Application";
    NSArray<NSString *> *uuids = [fm contentsOfDirectoryAtPath:containersRoot error:nil];
    for (NSString *uuid in uuids) {
        NSString *store = [[containersRoot stringByAppendingPathComponent:uuid]
                           stringByAppendingPathComponent:@"Library/Application Support/PRBPosterExtensionDataStore"];
        if ([fm fileExistsAtPath:store]) {
            [searchRoots addObject:store];
        }
    }

    NSString *bestPath = nil;
    NSDate *bestDate = nil;
    unsigned long long bestSize = 0;

    for (NSString *root in searchRoots) {
        NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:root];
        NSString *relPath = nil;
        NSUInteger scanned = 0;
        while ((relPath = [enumerator nextObject]) != nil && scanned < 1200) {
            scanned++;
            NSString *ext = relPath.pathExtension.lowercaseString;
            if (!([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"] ||
                  [ext isEqualToString:@"png"] || [ext isEqualToString:@"heic"])) {
                continue;
            }
            NSString *lower = relPath.lowercaseString;
            if ([lower containsString:@"home"] || [lower containsString:@"mask"] || [lower containsString:@"depth"]) {
                continue;
            }
            NSString *fullPath = [root stringByAppendingPathComponent:relPath];
            NSDictionary *attrs = [fm attributesOfItemAtPath:fullPath error:nil];
            unsigned long long fileSize = [attrs fileSize];
            if (fileSize < 25000) continue; // skip tiny icons/thumbnails

            NSDate *modDate = attrs[NSFileModificationDate];
            if (!bestDate || [modDate compare:bestDate] == NSOrderedDescending ||
                ([modDate compare:bestDate] == NSOrderedSame && fileSize > bestSize)) {
                bestDate = modDate;
                bestPath = fullPath;
                bestSize = fileSize;
            }
        }
    }

    if (bestPath) {
        if (outSig) {
            *outSig = [NSString stringWithFormat:@"pb:%@:%llu:%.0f", bestPath, bestSize, [bestDate timeIntervalSince1970]];
        }
        return [UIImage imageWithContentsOfFile:bestPath];
    }
    return nil;
}

- (UIImage *)_captureRawWallpaperImageWithSignature:(NSString **)outSignature {
    CDPrefs *prefs = [CDPrefs sharedPrefs];
    NSFileManager *fm = [NSFileManager defaultManager];

    // 1. User-selected custom wallpaper photo (highest priority when enabled)
    if (prefs.useCustomWallpaperImage && [fm fileExistsAtPath:kCDCustomWallpaperPath]) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:kCDCustomWallpaperPath error:nil];
        NSDate *mod = attrs[NSFileModificationDate];
        UIImage *customImg = [UIImage imageWithContentsOfFile:kCDCustomWallpaperPath];
        if (CDImageLooksNonEmpty(customImg)) {
            if (outSignature) {
                *outSignature = [NSString stringWithFormat:@"custom:%.0f:%llu", [mod timeIntervalSince1970], [attrs fileSize]];
            }
            return customImg;
        }
    }

    // 2. Live SBWallpaperController (iOS 15 + static wallpapers on iOS 16-17)
    Class sbWallpaperCls = NSClassFromString(@"SBWallpaperController");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if (sbWallpaperCls && [sbWallpaperCls respondsToSelector:sharedSel]) {
        @try {
            typedef id (*SharedInstIMP)(id, SEL);
            id controller = ((SharedInstIMP)objc_msgSend)(sbWallpaperCls, sharedSel);
            SEL imgSel = NSSelectorFromString(@"wallpaperImageForVariant:");
            if (controller && [controller respondsToSelector:imgSel]) {
                typedef UIImage *(*ImgForVariantIMP)(id, SEL, NSInteger);
                ImgForVariantIMP fn = (ImgForVariantIMP)objc_msgSend;
                UIImage *img = fn(controller, imgSel, 0); // 0 = Lock Screen
                if (CDImageLooksNonEmpty(img)) {
                    if (outSignature) *outSignature = [NSString stringWithFormat:@"sbwc:%p:%fx%f", img.CGImage, img.size.width, img.size.height];
                    return img;
                }
            }
        } @catch (NSException *e) {}
    }

    // 3. Classic LockBackground.cpbitmap (iOS 15-17)
    NSString *cpbitmapPath = @"/var/mobile/Library/SpringBoard/LockBackground.cpbitmap";
    if ([fm fileExistsAtPath:cpbitmapPath]) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:cpbitmapPath error:nil];
        UIImage *cpImg = CDLoadCPBitmapAtPath(cpbitmapPath);
        if (CDImageLooksNonEmpty(cpImg)) {
            if (outSignature) {
                *outSignature = [NSString stringWithFormat:@"cpb:%.0f:%llu",
                                 [attrs[NSFileModificationDate] timeIntervalSince1970], [attrs fileSize]];
            }
            return cpImg;
        }
    }

    // 4. iOS 16-17 PosterBoard stored Lock Screen wallpaper photo/snapshot
    NSString *pbSig = nil;
    UIImage *pbImg = CDFindNewestPosterBoardImage(&pbSig);
    if (CDImageLooksNonEmpty(pbImg)) {
        if (outSignature) *outSignature = pbSig;
        return pbImg;
    }

    // 5. LockBackgroundThumbnail.jpg fallback
    NSString *thumbPath = @"/var/mobile/Library/SpringBoard/LockBackgroundThumbnail.jpg";
    if ([fm fileExistsAtPath:thumbPath]) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:thumbPath error:nil];
        UIImage *thumbImg = [UIImage imageWithContentsOfFile:thumbPath];
        if (CDImageLooksNonEmpty(thumbImg)) {
            if (outSignature) {
                *outSignature = [NSString stringWithFormat:@"thumb:%.0f", [attrs[NSFileModificationDate] timeIntervalSince1970]];
            }
            return thumbImg;
        }
    }

    return nil;
}

#pragma mark - Vision + Fallback Universal Segmentation

static BOOL CDExtractGrayscaleFromPixelBuffer(CVPixelBufferRef pb, uint8_t **outBytes, size_t *outW, size_t *outH) {
    if (!pb) return NO;
    CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    size_t bpr = CVPixelBufferGetBytesPerRow(pb);
    OSType fmt = CVPixelBufferGetPixelFormatType(pb);
    void *base = CVPixelBufferGetBaseAddress(pb);

    if (!base || w == 0 || h == 0) {
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        return NO;
    }

    uint8_t *buf = (uint8_t *)malloc(w * h);
    if (!buf) {
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        return NO;
    }

    if (fmt == kCVPixelFormatType_OneComponent32Float) {
        for (size_t y = 0; y < h; y++) {
            const float *row = (const float *)((const uint8_t *)base + y * bpr);
            for (size_t x = 0; x < w; x++) {
                float v = row[x];
                if (v < 0.0f) v = 0.0f;
                if (v > 1.0f) v = 1.0f;
                buf[y * w + x] = (uint8_t)(v * 255.0f);
            }
        }
    } else if (fmt == kCVPixelFormatType_OneComponent8) {
        for (size_t y = 0; y < h; y++) {
            const uint8_t *row = (const uint8_t *)base + y * bpr;
            memcpy(buf + y * w, row, w);
        }
    } else {
        // Fallback via CIImage grayscale render
        CIImage *ci = [CIImage imageWithCVPixelBuffer:pb];
        CIContext *tmpCtx = [CIContext contextWithOptions:nil];
        CGColorSpaceRef grayCS = CGColorSpaceCreateDeviceGray();
        [tmpCtx render:ci toBitmap:buf rowBytes:w bounds:CGRectMake(0, 0, w, h) format:kCIFormatR8 colorSpace:grayCS];
        CGColorSpaceRelease(grayCS);
    }

    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    *outBytes = buf;
    *outW = w;
    *outH = h;
    return YES;
}

static CGFloat CDMaskCoverageRatio(const uint8_t *mask, size_t w, size_t h, uint8_t thresh) {
    if (!mask || w == 0 || h == 0) return 0.0;
    size_t count = 0;
    size_t total = w * h;
    for (size_t i = 0; i < total; i++) {
        if (mask[i] >= thresh) count++;
    }
    return (CGFloat)count / (CGFloat)total;
}

/// Engine 1 (iOS 17+): Apple Neural Engine Subject Lift (ANY foreground object!)
static BOOL CDRunIOS17ForegroundMask(CGImageRef cgImg, uint8_t **outMask, size_t *outW, size_t *outH) {
    Class reqCls = NSClassFromString(@"VNGenerateForegroundInstanceMaskRequest");
    if (!reqCls) return NO;

    @try {
        VNRequest *request = [[reqCls alloc] init];
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cgImg options:@{}];
        NSError *err = nil;
        if (![handler performRequests:@[request] error:&err] || err) {
            return NO;
        }
        id obs = request.results.firstObject;
        if (!obs) return NO;

        NSIndexSet *allInstances = nil;
        @try {
            allInstances = [obs valueForKey:@"allInstances"];
        } @catch (NSException *ex) {
            return NO;
        }
        if (![allInstances isKindOfClass:[NSIndexSet class]] || allInstances.count == 0) {
            return NO;
        }

        SEL genSel = NSSelectorFromString(@"generateScaledMaskForImageForInstances:fromRequestHandler:error:");
        if (![obs respondsToSelector:genSel]) return NO;

        NSError *maskErr = nil;
        CDGenerateScaledMaskIMP fn = (CDGenerateScaledMaskIMP)objc_msgSend;
        CVPixelBufferRef pb = fn(obs, genSel, allInstances, handler, &maskErr);
        if (!pb || maskErr) {
            if (pb) CVPixelBufferRelease(pb);
            return NO;
        }

        BOOL ok = CDExtractGrayscaleFromPixelBuffer(pb, outMask, outW, outH);
        CVPixelBufferRelease(pb);
        return ok;
    } @catch (NSException *ex) {
        return NO;
    }
}

/// Engine 2 (iOS 15–16): Vision Person Segmentation
static BOOL CDRunPersonSegmentationMask(CGImageRef cgImg, uint8_t **outMask, size_t *outW, size_t *outH) {
    if (@available(iOS 15.0, *)) {
        VNGeneratePersonSegmentationRequest *request = [[VNGeneratePersonSegmentationRequest alloc] init];
        request.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelBalanced;
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8;

        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cgImg options:@{}];
        NSError *err = nil;
        if (![handler performRequests:@[request] error:&err] || err) {
            return NO;
        }
        VNPixelBufferObservation *obs = request.results.firstObject;
        if (!obs || !obs.pixelBuffer) return NO;
        return CDExtractGrayscaleFromPixelBuffer(obs.pixelBuffer, outMask, outW, outH);
    }
    return NO;
}

/// Engine 3 (Universal Fallback for iOS 15-16 non-human subjects: Spider-Man, cars, mountains, anime, logos)
static BOOL CDRunUniversalSaliencyColorMask(CGImageRef cgImg, uint8_t **outMask, size_t *outW, size_t *outH) {
    size_t w = 256;
    size_t h = (size_t)MAX(128, (double)CGImageGetHeight(cgImg) / MAX(1.0, (double)CGImageGetWidth(cgImg)) * 256.0);
    if (h > 560) h = 560;

    uint8_t *rgba = (uint8_t *)calloc(w * h * 4, 1);
    if (!rgba) return NO;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(rgba, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        free(rgba);
        return NO;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cgImg);
    CGContextRelease(ctx);

    // Sample 5 top-sky/border background prototypes (top-left, top-mid-left, top-center, top-mid-right, top-right)
    float bgR[5], bgG[5], bgB[5];
    size_t sampleXs[5] = { w / 12, w / 4, w / 2, (w * 3) / 4, (w * 11) / 12 };
    size_t sampleY = MAX((size_t)2, h / 24);
    for (int k = 0; k < 5; k++) {
        size_t idx = (sampleY * w + sampleXs[k]) * 4;
        bgR[k] = rgba[idx + 0];
        bgG[k] = rgba[idx + 1];
        bgB[k] = rgba[idx + 2];
    }

    // Optional Vision attention saliency boost
    uint8_t *saliencyBuf = NULL;
    size_t salW = 0, salH = 0;
    VNGenerateAttentionBasedSaliencyImageRequest *salReq = [[VNGenerateAttentionBasedSaliencyImageRequest alloc] init];
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cgImg options:@{}];
    NSError *err = nil;
    if ([handler performRequests:@[salReq] error:&err] && !err) {
        VNSaliencyImageObservation *salObs = salReq.results.firstObject;
        if (salObs && salObs.pixelBuffer) {
            CDExtractGrayscaleFromPixelBuffer(salObs.pixelBuffer, &saliencyBuf, &salW, &salH);
        }
    }

    uint8_t *mask = (uint8_t *)calloc(w * h, 1);
    if (!mask) {
        free(rgba);
        if (saliencyBuf) free(saliencyBuf);
        return NO;
    }

    for (size_t y = 0; y < h; y++) {
        float yNorm = (float)y / (float)h;
        for (size_t x = 0; x < w; x++) {
            size_t idx = (y * w + x) * 4;
            float r = rgba[idx + 0];
            float g = rgba[idx + 1];
            float b = rgba[idx + 2];

            // Min color distance to top-border background prototypes
            float minDist = 999.0f;
            for (int k = 0; k < 5; k++) {
                float dr = r - bgR[k];
                float dg = g - bgG[k];
                float db = b - bgB[k];
                float d = sqrtf(dr * dr + dg * dg + db * db);
                if (d < minDist) minDist = d;
            }
            // Normalize color difference (~65 RGB units = clear subject edge)
            float colorScore = fminf(1.0f, fmaxf(0.0f, (minDist - 18.0f) / 70.0f));

            float salScore = 0.0f;
            if (saliencyBuf && salW > 0 && salH > 0) {
                size_t sx = (x * salW) / w;
                size_t sy = (y * salH) / h;
                if (sx >= salW) sx = salW - 1;
                if (sy >= salH) sy = salH - 1;
                salScore = (float)saliencyBuf[sy * salW + sx] / 255.0f;
            }

            // Combine color contrast + saliency, softly suppressing the very top status bar zone
            float topSuppress = (yNorm < 0.08f) ? (yNorm / 0.08f) : 1.0f;
            float combined = (colorScore * 0.72f + salScore * 0.48f) * topSuppress;
            if (combined > 1.0f) combined = 1.0f;
            mask[y * w + x] = (uint8_t)(combined * 255.0f);
        }
    }

    free(rgba);
    if (saliencyBuf) free(saliencyBuf);

    *outMask = mask;
    *outW = w;
    *outH = h;
    return YES;
}

static UIColor *CDExtractAdaptiveAccentColor(CGImageRef cgImg) {
    uint8_t pixels[16 * 16 * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, 16, 16, 8, 16 * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return [UIColor whiteColor];
    CGContextDrawImage(ctx, CGRectMake(0, 0, 16, 16), cgImg);
    CGContextRelease(ctx);

    // Pick a vibrant, bright pastel tint derived from the wallpaper's average hue
    double rSum = 0, gSum = 0, bSum = 0;
    for (int i = 0; i < 256; i++) {
        rSum += pixels[i * 4 + 0];
        gSum += pixels[i * 4 + 1];
        bSum += pixels[i * 4 + 2];
    }
    CGFloat r = (CGFloat)(rSum / (256.0 * 255.0));
    CGFloat g = (CGFloat)(gSum / (256.0 * 255.0));
    CGFloat b = (CGFloat)(bSum / (256.0 * 255.0));

    CGFloat h = 0, s = 0, br = 0, a = 1;
    UIColor *avg = [UIColor colorWithRed:r green:g blue:b alpha:1.0];
    [avg getHue:&h saturation:&s brightness:&br alpha:&a];

    // Lift brightness & soften saturation so clock stays crisp and readable over any background
    return [UIColor colorWithHue:h
                      saturation:MIN(0.45, MAX(0.18, s))
                      brightness:MAX(0.92, br)
                           alpha:1.0];
}

static NSArray<NSNumber *> *CDComputeTopContourProfile(const uint8_t *mask,
                                                       size_t w,
                                                       size_t h,
                                                       uint8_t threshold,
                                                       CGFloat *outMinY) {
    const NSUInteger kSamples = 128;
    double rawY[kSamples];
    double minFound = 1.0;

    size_t startRow = (size_t)(h * 0.07);
    size_t endRow = (size_t)(h * 0.88);
    if (endRow > h) endRow = h;

    for (NSUInteger i = 0; i < kSamples; i++) {
        size_t x = (size_t)(((double)i + 0.5) / (double)kSamples * (double)w);
        if (x >= w) x = w - 1;

        double foundY = 1.0;
        size_t consecutive = 0;
        for (size_t y = startRow; y < endRow; y++) {
            if (mask[y * w + x] >= threshold) {
                consecutive++;
                if (consecutive >= 3) {
                    foundY = (double)(y - 2) / (double)h;
                    break;
                }
            } else {
                consecutive = 0;
            }
        }
        rawY[i] = foundY;
        if (foundY < minFound) minFound = foundY;
    }

    // Smooth with a 5-tap moving average so adjacent digits flow organically along the object contour
    NSMutableArray<NSNumber *> *profile = [NSMutableArray arrayWithCapacity:kSamples];
    for (NSUInteger i = 0; i < kSamples; i++) {
        double sum = 0.0;
        NSInteger count = 0;
        for (NSInteger k = -2; k <= 2; k++) {
            NSInteger idx = (NSInteger)i + k;
            if (idx >= 0 && idx < (NSInteger)kSamples) {
                sum += rawY[idx];
                count++;
            }
        }
        [profile addObject:@(count > 0 ? (sum / (double)count) : 1.0)];
    }

    if (outMinY) *outMinY = (CGFloat)minFound;
    return [profile copy];
}

- (UIImage *)_buildCutoutImageFromWallpaper:(UIImage *)wallpaper
                                  maskBytes:(const uint8_t *)maskBytes
                                      maskW:(size_t)maskW
                                      maskH:(size_t)maskH
                                sensitivity:(CGFloat)sensitivity
                                    feather:(CGFloat)feather {
    if (!wallpaper.CGImage || !maskBytes || maskW == 0 || maskH == 0) return nil;

    // Apply soft threshold ramp based on sensitivity (0.10..0.90)
    float threshold = 1.0f - (float)sensitivity;
    float rampHalf = 0.06f;

    uint8_t *alphaMask = (uint8_t *)malloc(maskW * maskH);
    if (!alphaMask) return nil;

    for (size_t i = 0; i < maskW * maskH; i++) {
        float v = (float)maskBytes[i] / 255.0f;
        float t = (v - (threshold - rampHalf)) / (2.0f * rampHalf);
        if (t < 0.0f) t = 0.0f;
        if (t > 1.0f) t = 1.0f;
        // Smoothstep
        t = t * t * (3.0f - 2.0f * t);
        alphaMask[i] = (uint8_t)(t * 255.0f);
    }

    NSData *maskData = [NSData dataWithBytesNoCopy:alphaMask length:maskW * maskH freeWhenDone:YES];
    CGColorSpaceRef grayCS = CGColorSpaceCreateDeviceGray();
    CIImage *maskCI = [CIImage imageWithBitmapData:maskData
                                       bytesPerRow:maskW
                                              size:CGSizeMake(maskW, maskH)
                                            format:kCIFormatR8
                                        colorSpace:grayCS];
    CGColorSpaceRelease(grayCS);

    // Flip mask vertically because CoreImage origin is bottom-left while bitmap rows are top-down
    maskCI = [maskCI imageByApplyingTransform:CGAffineTransformMakeScale(1.0, -1.0)];
    maskCI = [maskCI imageByApplyingTransform:CGAffineTransformMakeTranslation(0.0, (CGFloat)maskH)];

    CIImage *wallCI = [[CIImage alloc] initWithCGImage:wallpaper.CGImage];
    CGSize wallSize = wallCI.extent.size;
    if (wallSize.width <= 0 || wallSize.height <= 0) return nil;

    // Scale mask to match wallpaper size
    CGFloat sx = wallSize.width / (CGFloat)maskW;
    CGFloat sy = wallSize.height / (CGFloat)maskH;
    maskCI = [maskCI imageByApplyingTransform:CGAffineTransformMakeScale(sx, sy)];

    // Apply optional feathering blur for silky anti-aliased edges
    if (feather > 0.1) {
        maskCI = [[maskCI imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:feather];
        maskCI = [maskCI imageByCroppingToRect:wallCI.extent];
    }

    // Blend wallpaper over transparent background using mask
    CIImage *clearBG = [CIImage imageWithColor:[CIColor colorWithRed:0 green:0 blue:0 alpha:0]];
    clearBG = [clearBG imageByCroppingToRect:wallCI.extent];

    CIFilter *blend = [CIFilter filterWithName:@"CIBlendWithMask"];
    [blend setValue:wallCI forKey:kCIInputImageKey];
    [blend setValue:clearBG forKey:kCIInputBackgroundImageKey];
    [blend setValue:maskCI forKey:kCIInputMaskImageKey];

    CIImage *output = blend.outputImage;
    if (!output) return nil;

    CGImageRef outCG = [self.ciContext createCGImage:output fromRect:wallCI.extent];
    if (!outCG) return nil;

    UIImage *cutout = [UIImage imageWithCGImage:outCG scale:UIScreen.mainScreen.scale orientation:UIImageOrientationUp];
    CGImageRelease(outCG);
    return cutout;
}

#pragma mark - Public Analysis Entrypoint

- (void)analyzeCurrentWallpaperForce:(BOOL)force
                          completion:(void (^)(CDWallpaperAnalysisResult *result))completion {
    if (self.isAnalyzing && !force) {
        if (completion && self.latestResult) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(self.latestResult); });
        }
        return;
    }

    CDPrefs *prefs = [CDPrefs sharedPrefs];
    CGFloat sensitivity = prefs.depthSensitivity;
    CGFloat feather = prefs.depthFeather;
    CGRect screenBounds = UIScreen.mainScreen.bounds;
    CGFloat screenScale = UIScreen.mainScreen.scale;
    // Target analysis/overlay resolution capped around ~900px tall for crisp Retina edges + low RAM
    CGFloat targetH = MIN(screenBounds.size.height * screenScale, 1280.0);
    CGFloat aspect = screenBounds.size.width / MAX(1.0, screenBounds.size.height);
    CGSize targetSize = CGSizeMake(round(targetH * aspect), round(targetH));

    self.isAnalyzing = YES;
    dispatch_async(self.analysisQueue, ^{
        @autoreleasepool {
            NSString *sig = nil;
            UIImage *rawWall = [self _captureRawWallpaperImageWithSignature:&sig];

            BOOL sameInput = (!force &&
                              sig != nil &&
                              [sig isEqualToString:self.lastSourceSignature] &&
                              fabs(self.lastSensitivity - sensitivity) < 0.01 &&
                              fabs(self.lastFeather - feather) < 0.05 &&
                              self.latestResult != nil);

            if (sameInput) {
                self.isAnalyzing = NO;
                if (completion) {
                    CDWallpaperAnalysisResult *cached = self.latestResult;
                    dispatch_async(dispatch_get_main_queue(), ^{ completion(cached); });
                }
                return;
            }

            CDWallpaperAnalysisResult *res = [[CDWallpaperAnalysisResult alloc] init];
            res.adaptiveAccentColor = [UIColor whiteColor];
            res.contourTopY = @[];
            res.hasValidSubject = NO;
            res.subjectTopMinY = 1.0;

            if (rawWall) {
                UIImage *cropped = CDAspectFillCropImage(rawWall, targetSize);
                if (cropped.CGImage) {
                    res.adaptiveAccentColor = CDExtractAdaptiveAccentColor(cropped.CGImage);

                    uint8_t *maskBytes = NULL;
                    size_t maskW = 0, maskH = 0;
                    uint8_t threshByte = (uint8_t)MAX(15, MIN(240, (int)((1.0 - sensitivity) * 255.0)));

                    // Try Engine 1 (iOS 17+ Subject Lift)
                    BOOL gotMask = CDRunIOS17ForegroundMask(cropped.CGImage, &maskBytes, &maskW, &maskH);
                    if (gotMask) {
                        CGFloat cov = CDMaskCoverageRatio(maskBytes, maskW, maskH, threshByte);
                        if (cov < 0.015 || cov > 0.94) {
                            free(maskBytes);
                            maskBytes = NULL;
                            gotMask = NO;
                        }
                    }

                    // Try Engine 2 (iOS 15-16 Person Segmentation)
                    if (!gotMask) {
                        gotMask = CDRunPersonSegmentationMask(cropped.CGImage, &maskBytes, &maskW, &maskH);
                        if (gotMask) {
                            CGFloat cov = CDMaskCoverageRatio(maskBytes, maskW, maskH, threshByte);
                            if (cov < 0.015 || cov > 0.94) {
                                free(maskBytes);
                                maskBytes = NULL;
                                gotMask = NO;
                            }
                        }
                    }

                    // Try Engine 3 (Universal Saliency + Background Contrast for non-human subjects on iOS 15-16)
                    if (!gotMask) {
                        gotMask = CDRunUniversalSaliencyColorMask(cropped.CGImage, &maskBytes, &maskW, &maskH);
                    }

                    if (gotMask && maskBytes && maskW > 0 && maskH > 0) {
                        CGFloat cov = CDMaskCoverageRatio(maskBytes, maskW, maskH, threshByte);
                        if (cov >= 0.01 && cov <= 0.94) {
                            CGFloat minY = 1.0;
                            res.contourTopY = CDComputeTopContourProfile(maskBytes, maskW, maskH, threshByte, &minY);
                            res.subjectTopMinY = minY;
                            res.hasValidSubject = YES;
                            res.foregroundCutoutImage = [self _buildCutoutImageFromWallpaper:cropped
                                                                                   maskBytes:maskBytes
                                                                                       maskW:maskW
                                                                                       maskH:maskH
                                                                                 sensitivity:sensitivity
                                                                                     feather:feather];
                        }
                        free(maskBytes);
                    }
                }
            }

            self.latestResult = res;
            self.lastSourceSignature = sig;
            self.lastSensitivity = sensitivity;
            self.lastFeather = feather;
            self.isAnalyzing = NO;

            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(res);
                });
            }
        }
    });
}

@end
