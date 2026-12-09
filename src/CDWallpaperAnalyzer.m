#import "CDWallpaperAnalyzer.h"
#import "CDPrefs.h"
#import <Vision/Vision.h>
#import <CoreImage/CoreImage.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

@implementation CDWallpaperAnalysisResult
@end

typedef CFArrayRef (*CDCPBitmapCreateImagesFromDataFunc)(CFDataRef cpbitmap, void *arg2, int arg3, void *arg4);
typedef CVPixelBufferRef (*CDGenerateScaledMaskIMP)(id, SEL, NSIndexSet *, VNImageRequestHandler *, NSError **);

@interface CDWallpaperAnalyzer ()
@property (nonatomic, strong, readwrite) CDWallpaperAnalysisResult *latestResult;
@property (nonatomic, strong) dispatch_queue_t analysisQueue;
@property (nonatomic, strong) CIContext *ciContext;
@property (nonatomic, assign) BOOL isAnalyzing;
@property (nonatomic, copy) NSString *lastSourceSignature;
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
        // Disable intermediate GPU texture caching so SpringBoard RAM stays minimal
        _ciContext = [CIContext contextWithOptions:@{
            kCIContextUseSoftwareRenderer: @NO,
            kCIContextCacheIntermediates: @NO
        }];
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
        if (a > 20 && (r + g + b) > 10) {
            nonDarkCount++;
        }
    }
    return nonDarkCount >= 2;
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
            if (fileSize < 25000) continue;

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

    // 1. User-selected custom wallpaper photo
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
                UIImage *img = fn(controller, imgSel, 0);
                if (CDImageLooksNonEmpty(img)) {
                    if (outSignature) *outSignature = [NSString stringWithFormat:@"sbwc:%p:%fx%f", img.CGImage, img.size.width, img.size.height];
                    return img;
                }
            }
        } @catch (NSException *e) {}
    }

    // 3. Classic LockBackground.cpbitmap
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

    // 4. iOS 16-17 PosterBoard stored Lock Screen wallpaper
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

#pragma mark - PixelBuffer Extraction

/// Extracts grayscale top-down bytes from CVPixelBuffer. If flipVertical is YES, flips rows (needed for VNSaliencyImageObservation!).
static BOOL CDExtractGrayscaleFromPixelBuffer(CVPixelBufferRef pb,
                                              BOOL flipVertical,
                                              uint8_t **outBytes,
                                              size_t *outW,
                                              size_t *outH) {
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
            size_t dstY = flipVertical ? (h - 1 - y) : y;
            const float *row = (const float *)((const uint8_t *)base + y * bpr);
            for (size_t x = 0; x < w; x++) {
                float v = row[x];
                if (v < 0.0f) v = 0.0f;
                if (v > 1.0f) v = 1.0f;
                buf[dstY * w + x] = (uint8_t)(v * 255.0f);
            }
        }
    } else if (fmt == kCVPixelFormatType_OneComponent8) {
        for (size_t y = 0; y < h; y++) {
            size_t dstY = flipVertical ? (h - 1 - y) : y;
            const uint8_t *row = (const uint8_t *)base + y * bpr;
            memcpy(buf + dstY * w, row, w);
        }
    } else {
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

#pragma mark - Engine 1 (iOS 17+ Neural Subject Lift) & Engine 2 (iOS 15-16 Person Segmentation)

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

        BOOL ok = CDExtractGrayscaleFromPixelBuffer(pb, NO, outMask, outW, outH);
        CVPixelBufferRelease(pb);
        return ok;
    } @catch (NSException *ex) {
        return NO;
    }
}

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
        return CDExtractGrayscaleFromPixelBuffer(obs.pixelBuffer, NO, outMask, outW, outH);
    }
    return NO;
}

#pragma mark - Engine 3: True Background Flood-Fill + Edge Barrier + Main Subject Component

static inline float CDRGBDist(const uint8_t *rgba, size_t i1, size_t i2) {
    float dr = (float)rgba[i1 * 4 + 0] - (float)rgba[i2 * 4 + 0];
    float dg = (float)rgba[i1 * 4 + 1] - (float)rgba[i2 * 4 + 1];
    float db = (float)rgba[i1 * 4 + 2] - (float)rgba[i2 * 4 + 2];
    return sqrtf(dr * dr + dg * dg + db * db);
}

static inline float CDRGBDistToColor(const uint8_t *rgba, size_t idx, float cr, float cg, float cb) {
    float dr = (float)rgba[idx * 4 + 0] - cr;
    float dg = (float)rgba[idx * 4 + 1] - cg;
    float db = (float)rgba[idx * 4 + 2] - cb;
    return sqrtf(dr * dr + dg * dg + db * db);
}

/// Separates true border-connected background from foreground objects using Sobel edge barriers,
/// BFS flood-fill from sky/borders, connected-component filtering (drops floating text/lines),
/// and correctly Y-oriented Vision saliency scoring.
static BOOL CDRunBackgroundAwareSubjectMask(CGImageRef cgImg,
                                            CGFloat sensitivity,
                                            uint8_t **outMask,
                                            size_t *outW,
                                            size_t *outH) {
    size_t w = 256;
    double ratio = (double)CGImageGetHeight(cgImg) / MAX(1.0, (double)CGImageGetWidth(cgImg));
    size_t h = (size_t)MAX(128.0, MIN(560.0, round(ratio * (double)w)));
    size_t total = w * h;

    uint8_t *rgba = (uint8_t *)calloc(total * 4, 1);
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

    // 1. Compute luminance + Sobel edge magnitude (acts as barrier around anime outlines / subject silhouettes)
    uint8_t *luma = (uint8_t *)malloc(total);
    uint8_t *edge = (uint8_t *)calloc(total, 1);
    if (!luma || !edge) {
        free(rgba); free(luma); free(edge);
        return NO;
    }
    for (size_t i = 0; i < total; i++) {
        luma[i] = (uint8_t)((rgba[i * 4 + 0] * 77 + rgba[i * 4 + 1] * 150 + rgba[i * 4 + 2] * 29) >> 8);
    }
    for (size_t y = 1; y + 1 < h; y++) {
        for (size_t x = 1; x + 1 < w; x++) {
            int gx = -luma[(y - 1) * w + (x - 1)] + luma[(y - 1) * w + (x + 1)]
                     - 2 * luma[y * w + (x - 1)]  + 2 * luma[y * w + (x + 1)]
                     - luma[(y + 1) * w + (x - 1)] + luma[(y + 1) * w + (x + 1)];
            int gy = -luma[(y - 1) * w + (x - 1)] - 2 * luma[(y - 1) * w + x] - luma[(y - 1) * w + (x + 1)]
                     + luma[(y + 1) * w + (x - 1)] + 2 * luma[(y + 1) * w + x] + luma[(y + 1) * w + (x + 1)];
            int mag = (abs(gx) + abs(gy)) >> 2;
            edge[y * w + x] = (uint8_t)(mag > 255 ? 255 : mag);
        }
    }
    free(luma);

    // Dilate edge barrier by 1px (3x3 max) so tiny breaks in hair/manga outlines stay watertight against background flood-fill
    uint8_t *edgeSealed = (uint8_t *)calloc(total, 1);
    if (edgeSealed) {
        for (size_t y = 1; y + 1 < h; y++) {
            for (size_t x = 1; x + 1 < w; x++) {
                uint8_t m = edge[y * w + x];
                for (int dy = -1; dy <= 1; dy++) {
                    for (int dx = -1; dx <= 1; dx++) {
                        uint8_t v = edge[(y + dy) * w + (x + dx)];
                        if (v > m) m = v;
                    }
                }
                edgeSealed[y * w + x] = m;
            }
        }
        free(edge);
        edge = edgeSealed;
    }

    // 2. Determine dominant border background color (robust median-like cluster across top & upper side borders)
    // Collect border samples from top 3 rows + upper 50% of left & right edges
    size_t maxSamples = w * 3 + h;
    size_t *borderIdxs = (size_t *)malloc(sizeof(size_t) * maxSamples);
    size_t borderCount = 0;
    for (size_t y = 0; y < 3 && y < h; y++) {
        for (size_t x = 0; x < w; x += 2) {
            if (edge[y * w + x] < 24) borderIdxs[borderCount++] = y * w + x;
        }
    }
    for (size_t y = 3; y < h / 2; y += 2) {
        if (edge[y * w + 1] < 24) borderIdxs[borderCount++] = y * w + 1;
        if (edge[y * w + (w - 2)] < 24) borderIdxs[borderCount++] = y * w + (w - 2);
    }

    // Find the medoid (most-supported dominant background color, ignoring red text/ornaments on border!)
    float bgR = 0, bgG = 0, bgB = 0;
    if (borderCount > 0) {
        size_t bestIdx = borderIdxs[0];
        size_t bestVotes = 0;
        size_t step = MAX((size_t)1, borderCount / 64);
        for (size_t a = 0; a < borderCount; a += step) {
            size_t idxA = borderIdxs[a];
            size_t votes = 0;
            for (size_t b = 0; b < borderCount; b += step) {
                if (CDRGBDist(rgba, idxA, borderIdxs[b]) < 32.0f) votes++;
            }
            if (votes > bestVotes) {
                bestVotes = votes;
                bestIdx = idxA;
            }
        }
        // Average all border pixels within 32 RGB units of the winning medoid
        double rSum = 0, gSum = 0, bSum = 0;
        size_t avgCnt = 0;
        for (size_t i = 0; i < borderCount; i++) {
            size_t idx = borderIdxs[i];
            if (CDRGBDist(rgba, idx, bestIdx) < 34.0f) {
                rSum += rgba[idx * 4 + 0];
                gSum += rgba[idx * 4 + 1];
                bSum += rgba[idx * 4 + 2];
                avgCnt++;
            }
        }
        if (avgCnt > 0) {
            bgR = (float)(rSum / avgCnt);
            bgG = (float)(gSum / avgCnt);
            bgB = (float)(bSum / avgCnt);
        }
    }
    free(borderIdxs);

    // 3. BFS Flood-Fill of border-connected background!
    // Higher sensitivity => tighter background tolerance (preserves subtle subject edges)
    float sens = (float)MAX(0.10, MIN(0.90, sensitivity));
    float globalTol = 68.0f - sens * 44.0f; // 0.5 -> ~46 RGB units, 0.8 -> ~33, 0.2 -> ~59
    float stepTol = 26.0f - sens * 12.0f;   // Allows smooth sky gradients without jumping across object borders
    uint8_t edgeWall = (uint8_t)(48.0f - sens * 24.0f); // Hard stop on object outlines

    uint8_t *isBg = (uint8_t *)calloc(total, 1);
    uint32_t *queue = (uint32_t *)malloc(sizeof(uint32_t) * total);
    if (!isBg || !queue) {
        free(rgba); free(edge); free(isBg); free(queue);
        return NO;
    }

    size_t qHead = 0, qTail = 0;
    // Seed from top edge and upper 65% of left & right edges wherever pixel matches background
    for (size_t x = 0; x < w; x++) {
        size_t idx = x;
        if (edge[idx] < edgeWall && CDRGBDistToColor(rgba, idx, bgR, bgG, bgB) < globalTol) {
            isBg[idx] = 1;
            queue[qTail++] = (uint32_t)idx;
        }
    }
    for (size_t y = 1; y < (h * 65) / 100; y++) {
        size_t leftIdx = y * w;
        if (!isBg[leftIdx] && edge[leftIdx] < edgeWall && CDRGBDistToColor(rgba, leftIdx, bgR, bgG, bgB) < globalTol) {
            isBg[leftIdx] = 1;
            queue[qTail++] = (uint32_t)leftIdx;
        }
        size_t rightIdx = y * w + (w - 1);
        if (!isBg[rightIdx] && edge[rightIdx] < edgeWall && CDRGBDistToColor(rgba, rightIdx, bgR, bgG, bgB) < globalTol) {
            isBg[rightIdx] = 1;
            queue[qTail++] = (uint32_t)rightIdx;
        }
    }

    // BFS propagation through smooth background up to object boundaries
    while (qHead < qTail) {
        uint32_t cur = queue[qHead++];
        size_t cx = cur % w;
        size_t cy = cur / w;

        const int dx[4] = { -1, 1, 0, 0 };
        const int dy[4] = { 0, 0, -1, 1 };
        for (int d = 0; d < 4; d++) {
            int nx = (int)cx + dx[d];
            int ny = (int)cy + dy[d];
            if (nx < 0 || nx >= (int)w || ny < 0 || ny >= (int)h) continue;
            size_t nIdx = (size_t)ny * w + (size_t)nx;
            if (isBg[nIdx]) continue;
            if (edge[nIdx] >= edgeWall) continue;

            float dGlobal = CDRGBDistToColor(rgba, nIdx, bgR, bgG, bgB);
            float dStep = CDRGBDist(rgba, cur, nIdx);
            if (dStep <= stepTol && dGlobal <= globalTol * 1.45f) {
                isBg[nIdx] = 1;
                queue[qTail++] = (uint32_t)nIdx;
            }
        }
    }

    // 4. Correctly Y-FLIPPED Vision Attention Saliency (for scoring which component is the true subject!)
    uint8_t *saliencyBuf = NULL;
    size_t salW = 0, salH = 0;
    VNGenerateAttentionBasedSaliencyImageRequest *salReq = [[VNGenerateAttentionBasedSaliencyImageRequest alloc] init];
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cgImg options:@{}];
    NSError *err = nil;
    if ([handler performRequests:@[salReq] error:&err] && !err) {
        VNSaliencyImageObservation *salObs = salReq.results.firstObject;
        if (salObs && salObs.pixelBuffer) {
            // CRITICAL: VNSaliencyImageObservation pixelBuffer is bottom-up -> flipVertical = YES!
            CDExtractGrayscaleFromPixelBuffer(salObs.pixelBuffer, YES, &saliencyBuf, &salW, &salH);
        }
    }

    // Check how much background flood-fill found
    size_t bgCount = 0;
    for (size_t i = 0; i < total; i++) {
        if (isBg[i]) bgCount++;
    }
    float bgRatio = (float)bgCount / (float)total;

    uint8_t *mask = (uint8_t *)calloc(total, 1);
    if (!mask) {
        free(rgba); free(edge); free(isBg); free(queue);
        if (saliencyBuf) free(saliencyBuf);
        return NO;
    }

    if (bgRatio >= 0.10f && bgRatio <= 0.96f) {
        // 5. Connected-component analysis on foreground (!isBg) to keep ONLY the real main object(s)
        //    and discard thin background lines, corner kanji text, and tiny noise specks!
        int32_t *compId = (int32_t *)malloc(sizeof(int32_t) * total);
        if (compId) {
            memset(compId, -1, sizeof(int32_t) * total);

            typedef struct {
                size_t area;
                size_t minX, maxX, minY, maxY;
                double salSum;
                double score;
                BOOL keep;
            } CDCompInfo;

            size_t compCap = 64;
            size_t compCount = 0;
            CDCompInfo *comps = (CDCompInfo *)calloc(compCap, sizeof(CDCompInfo));

            for (size_t i = 0; i < total; i++) {
                if (isBg[i] || compId[i] != -1) continue;

                if (compCount >= compCap) {
                    compCap *= 2;
                    comps = (CDCompInfo *)realloc(comps, sizeof(CDCompInfo) * compCap);
                }
                int32_t cid = (int32_t)compCount++;
                CDCompInfo *info = &comps[cid];
                info->area = 0;
                info->minX = w; info->maxX = 0;
                info->minY = h; info->maxY = 0;
                info->salSum = 0.0;
                info->score = 0.0;
                info->keep = NO;

                size_t ch = 0, ct = 0;
                compId[i] = cid;
                queue[ct++] = (uint32_t)i;

                while (ch < ct) {
                    uint32_t cur = queue[ch++];
                    size_t cx = cur % w;
                    size_t cy = cur / w;

                    info->area++;
                    if (cx < info->minX) info->minX = cx;
                    if (cx > info->maxX) info->maxX = cx;
                    if (cy < info->minY) info->minY = cy;
                    if (cy > info->maxY) info->maxY = cy;

                    if (saliencyBuf && salW > 0 && salH > 0) {
                        size_t sx = (cx * salW) / w;
                        size_t sy = (cy * salH) / h;
                        if (sx >= salW) sx = salW - 1;
                        if (sy >= salH) sy = salH - 1;
                        info->salSum += (double)saliencyBuf[sy * salW + sx] / 255.0;
                    }

                    const int dx[4] = { -1, 1, 0, 0 };
                    const int dy[4] = { 0, 0, -1, 1 };
                    for (int d = 0; d < 4; d++) {
                        int nx = (int)cx + dx[d];
                        int ny = (int)cy + dy[d];
                        if (nx < 0 || nx >= (int)w || ny < 0 || ny >= (int)h) continue;
                        size_t nIdx = (size_t)ny * w + (size_t)nx;
                        if (!isBg[nIdx] && compId[nIdx] == -1) {
                            compId[nIdx] = cid;
                            queue[ct++] = (uint32_t)nIdx;
                        }
                    }
                }
            }

            // Score components: favor real foreground objects (substantial area + lower/center mass + saliency)
            double bestScore = 0.0;
            size_t bestArea = 0;
            for (size_t c = 0; c < compCount; c++) {
                CDCompInfo *info = &comps[c];
                size_t boxW = (info->maxX >= info->minX) ? (info->maxX - info->minX + 1) : 0;
                double areaRatio = (double)info->area / (double)total;

                // Reject tiny specks (< 1.2% of screen)
                if (areaRatio < 0.012) continue;
                // Reject thin decorative border lines (width < 8% of screen and small area)
                if (boxW < (w * 8) / 100 && areaRatio < 0.05) continue;
                // Reject floating text/logos trapped entirely in the top 30% of the screen
                if (info->maxY < (h * 30) / 100) continue;

                double avgSal = (info->area > 0) ? (info->salSum / (double)info->area) : 0.2;
                BOOL reachesLowerHalf = (info->maxY > (h * 55) / 100);
                double score = (double)info->area * (reachesLowerHalf ? 2.5 : 1.0) * (0.45 + avgSal);
                info->score = score;
                if (score > bestScore) {
                    bestScore = score;
                    bestArea = info->area;
                }
            }

            // Keep primary subject + any other major object (>= 28% of primary area)
            for (size_t c = 0; c < compCount; c++) {
                if (comps[c].score > 0.0 &&
                    (comps[c].score >= bestScore * 0.99 || comps[c].area >= (size_t)(bestArea * 0.28))) {
                    comps[c].keep = YES;
                }
            }

            for (size_t i = 0; i < total; i++) {
                int32_t cid = compId[i];
                if (cid >= 0 && comps[cid].keep) {
                    mask[i] = 255;
                }
            }

            // 1px morphological closing (dilate then erode) to seal thin line-art gaps cleanly
            uint8_t *tmp = (uint8_t *)calloc(total, 1);
            if (tmp) {
                for (size_t y = 1; y + 1 < h; y++) {
                    for (size_t x = 1; x + 1 < w; x++) {
                        size_t idx = y * w + x;
                        if (mask[idx] || mask[idx - 1] || mask[idx + 1] || mask[idx - w] || mask[idx + w]) {
                            tmp[idx] = 255;
                        }
                    }
                }
                for (size_t y = 1; y + 1 < h; y++) {
                    for (size_t x = 1; x + 1 < w; x++) {
                        size_t idx = y * w + x;
                        if (tmp[idx] && tmp[idx - 1] && tmp[idx + 1] && tmp[idx - w] && tmp[idx + w]) {
                            mask[idx] = 255;
                        } else {
                            mask[idx] = 0;
                        }
                    }
                }
                free(tmp);
            }

            free(comps);
            free(compId);
        }
    } else if (saliencyBuf && salW > 0 && salH > 0) {
        // Complex textured photo fallback (busy forest/city background on iOS 15-16):
        // Intersect correctly-oriented saliency with non-background color difference so pure sky NEVER leaks!
        for (size_t y = 0; y < h; y++) {
            float yNorm = (float)y / (float)h;
            for (size_t x = 0; x < w; x++) {
                size_t idx = y * w + x;
                if (isBg[idx]) continue;

                size_t sx = (x * salW) / w;
                size_t sy = (y * salH) / h;
                if (sx >= salW) sx = salW - 1;
                if (sy >= salH) sy = salH - 1;
                float sal = (float)saliencyBuf[sy * salW + sx] / 255.0f;
                float dist = CDRGBDistToColor(rgba, idx, bgR, bgG, bgB);
                float col = fminf(1.0f, fmaxf(0.0f, (dist - 18.0f) / 60.0f));
                float topSuppress = (yNorm < 0.10f) ? (yNorm / 0.10f) : 1.0f;
                // Multiplicative gate: requires BOTH saliency AND non-background contrast!
                float v = (sal * (0.35f + 0.65f * col)) * topSuppress;
                if (v > 1.0f) v = 1.0f;
                mask[idx] = (uint8_t)(v * 255.0f);
            }
        }
    }

    free(rgba);
    free(edge);
    free(isBg);
    free(queue);
    if (saliencyBuf) free(saliencyBuf);

    *outMask = mask;
    *outW = w;
    *outH = h;
    return YES;
}

#pragma mark - Adaptive Accent, Contour Profile & Open Background Map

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

    return [UIColor colorWithHue:h
                      saturation:MIN(0.45, MAX(0.18, s))
                      brightness:MAX(0.92, br)
                           alpha:1.0];
}

static void CDAnalyzeBackgroundAndContour(const uint8_t *mask,
                                          size_t w,
                                          size_t h,
                                          uint8_t threshold,
                                          CDWallpaperAnalysisResult *res) {
    const NSUInteger kSamples = 128;
    double rawY[kSamples];
    double minFound = 1.0;

    size_t startRow = (size_t)(h * 0.06);
    size_t endRow = (size_t)(h * 0.90);
    if (endRow > h) endRow = h;

    double topWeightedXSum = 0.0;
    double topWeightSum = 0.0;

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

    // Smooth ONLY valid object columns with a 5-tap median/average, preserving open background (1.0) boundaries cleanly!
    double smoothY[kSamples];
    NSMutableArray<NSNumber *> *profile = [NSMutableArray arrayWithCapacity:kSamples];
    for (NSUInteger i = 0; i < kSamples; i++) {
        if (rawY[i] >= 0.95) {
            smoothY[i] = 1.0;
        } else {
            double sum = 0.0;
            NSInteger count = 0;
            for (NSInteger k = -2; k <= 2; k++) {
                NSInteger idx = (NSInteger)i + k;
                if (idx >= 0 && idx < (NSInteger)kSamples && rawY[idx] < 0.95) {
                    sum += rawY[idx];
                    count++;
                }
            }
            smoothY[i] = (count > 0) ? (sum / (double)count) : rawY[i];
        }
        [profile addObject:@(smoothY[i])];

        // Compute center of mass of the object's crown (within 0.14 of minFound)
        if (smoothY[i] < 0.95 && smoothY[i] <= minFound + 0.14) {
            double weight = 1.0 - (smoothY[i] - minFound);
            topWeightedXSum += ((double)i / (double)kSamples) * weight;
            topWeightSum += weight;
        }
    }

    // Compute largest open background rectangle in upper 62% of screen (y in [0.08 .. 0.62])
    // Helps Pixel Stacked & Pixel Minimal styles sit cleanly in pure background!
    double bestArea = 0.0;
    CGRect bestRect = CGRectMake(0.06, 0.08, 0.88, MAX(0.18, minFound - 0.08));
    for (NSUInteger left = 4; left < kSamples - 24; left += 4) {
        double minColH = 0.62;
        for (NSUInteger right = left + 20; right < kSamples - 4; right += 4) {
            for (NSUInteger c = right - 4; c <= right; c++) {
                double cap = MIN(0.62, smoothY[c]);
                if (cap < minColH) minColH = cap;
            }
            double rectH = minColH - 0.08;
            double rectW = (double)(right - left) / (double)kSamples;
            if (rectH >= 0.16 && rectW >= 0.30) {
                double area = rectW * rectH;
                if (area > bestArea) {
                    bestArea = area;
                    bestRect = CGRectMake((double)left / (double)kSamples, 0.08, rectW, rectH);
                }
            }
        }
    }

    res.contourTopY = [profile copy];
    res.subjectTopMinY = (CGFloat)minFound;
    res.subjectCenterX = (topWeightSum > 0.001) ? (CGFloat)(topWeightedXSum / topWeightSum) : 0.5;
    res.openBackgroundBottomY = (CGFloat)MIN(0.55, MAX(0.18, minFound));
    res.bestBackgroundRect = bestRect;
}

#pragma mark - Cutout Compositing (Guaranteed Top-Down Orientation Match!)

- (UIImage *)_buildCutoutImageFromWallpaper:(UIImage *)wallpaper
                                  maskBytes:(const uint8_t *)maskBytes
                                      maskW:(size_t)maskW
                                      maskH:(size_t)maskH
                                sensitivity:(CGFloat)sensitivity
                                    feather:(CGFloat)feather {
    if (!wallpaper.CGImage || !maskBytes || maskW == 0 || maskH == 0) return nil;

    // For binary masks (0 / 255) from flood-fill, threshold = 0.5 works cleanly;
    // for soft neural masks (Vision), sensitivity tunes edge tightness.
    float threshold = 1.0f - (float)sensitivity;
    float rampHalf = 0.05f;

    uint8_t *alphaMask = (uint8_t *)malloc(maskW * maskH);
    if (!alphaMask) return nil;

    for (size_t i = 0; i < maskW * maskH; i++) {
        float v = (float)maskBytes[i] / 255.0f;
        float t = (v - (threshold - rampHalf)) / (2.0f * rampHalf);
        if (t < 0.0f) t = 0.0f;
        if (t > 1.0f) t = 1.0f;
        t = t * t * (3.0f - 2.0f * t);
        alphaMask[i] = (uint8_t)(t * 255.0f);
    }

    // Build a top-down CGImageRef from alphaMask so CIImage orientation matches wallpaper.CGImage 100% identically!
    CGColorSpaceRef grayCS = CGColorSpaceCreateDeviceGray();
    CGContextRef maskCtx = CGBitmapContextCreate(alphaMask, maskW, maskH, 8, maskW, grayCS, kCGImageAlphaNone);
    CGColorSpaceRelease(grayCS);
    if (!maskCtx) {
        free(alphaMask);
        return nil;
    }
    CGImageRef maskCG = CGBitmapContextCreateImage(maskCtx);
    CGContextRelease(maskCtx);
    free(alphaMask);
    if (!maskCG) return nil;

    CIImage *maskCI = [[CIImage alloc] initWithCGImage:maskCG];
    CGImageRelease(maskCG);

    CIImage *wallCI = [[CIImage alloc] initWithCGImage:wallpaper.CGImage];
    CGSize wallSize = wallCI.extent.size;
    if (wallSize.width <= 0 || wallSize.height <= 0) return nil;

    CGFloat sx = wallSize.width / (CGFloat)maskW;
    CGFloat sy = wallSize.height / (CGFloat)maskH;
    maskCI = [maskCI imageByApplyingTransform:CGAffineTransformMakeScale(sx, sy)];

    if (feather > 0.1) {
        maskCI = [[maskCI imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:feather];
        maskCI = [maskCI imageByCroppingToRect:wallCI.extent];
    }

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
    // Cap cutout height to 960px for crisp Retina edges with ~45% lower SpringBoard memory footprint
    CGFloat targetH = MIN(screenBounds.size.height * screenScale, 960.0);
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
            res.subjectCenterX = 0.5;
            res.openBackgroundBottomY = 0.45;
            res.bestBackgroundRect = CGRectMake(0.06, 0.08, 0.88, 0.36);

            if (rawWall) {
                UIImage *cropped = CDAspectFillCropImage(rawWall, targetSize);
                if (cropped.CGImage) {
                    res.adaptiveAccentColor = CDExtractAdaptiveAccentColor(cropped.CGImage);

                    uint8_t *maskBytes = NULL;
                    size_t maskW = 0, maskH = 0;
                    uint8_t threshByte = (uint8_t)MAX(15, MIN(240, (int)((1.0 - sensitivity) * 255.0)));

                    // Engine 1 (iOS 17+ Neural Subject Lift)
                    BOOL gotMask = CDRunIOS17ForegroundMask(cropped.CGImage, &maskBytes, &maskW, &maskH);
                    if (gotMask) {
                        CGFloat cov = CDMaskCoverageRatio(maskBytes, maskW, maskH, threshByte);
                        if (cov < 0.02 || cov > 0.90) {
                            free(maskBytes);
                            maskBytes = NULL;
                            gotMask = NO;
                        }
                    }

                    // Engine 2 (iOS 15-16 Person Segmentation for real human photos)
                    if (!gotMask) {
                        gotMask = CDRunPersonSegmentationMask(cropped.CGImage, &maskBytes, &maskW, &maskH);
                        if (gotMask) {
                            CGFloat cov = CDMaskCoverageRatio(maskBytes, maskW, maskH, threshByte);
                            if (cov < 0.03 || cov > 0.90) {
                                free(maskBytes);
                                maskBytes = NULL;
                                gotMask = NO;
                            }
                        }
                    }

                    // Engine 3 (True Border-Background Flood-Fill + Edge Barrier + Main Subject Component)
                    if (!gotMask) {
                        gotMask = CDRunBackgroundAwareSubjectMask(cropped.CGImage, sensitivity, &maskBytes, &maskW, &maskH);
                        if (gotMask) {
                            // Binary/clean mask from Engine 3 uses midpoint threshold
                            threshByte = 128;
                        }
                    }

                    if (gotMask && maskBytes && maskW > 0 && maskH > 0) {
                        CGFloat cov = CDMaskCoverageRatio(maskBytes, maskW, maskH, threshByte);
                        if (cov >= 0.015 && cov <= 0.92) {
                            CDAnalyzeBackgroundAndContour(maskBytes, maskW, maskH, threshByte, res);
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
