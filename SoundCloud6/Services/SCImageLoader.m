//
//  SCImageLoader.m
//  SoundCloud6
//

#import "SCImageLoader.h"
#import "SCAPIClient.h"
#import "SCURLFetcher.h"

@interface SCImageLoader ()
@property (nonatomic, strong) NSCache *memoryCache;
@property (nonatomic, copy) NSString *tempCacheDir;
@property (nonatomic, copy) NSString *pinnedCacheDir;
@property (nonatomic, strong) UIImage *cachedPlaceholder;
@end

@implementation SCImageLoader

+ (instancetype)sharedLoader {
    static SCImageLoader *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[SCImageLoader alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        _memoryCache = [[NSCache alloc] init];
        _memoryCache.countLimit = 40; // Conservative for iPhone 4s 512MB RAM

        NSString *cachesDir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) lastObject];
        _tempCacheDir = [cachesDir stringByAppendingPathComponent:@"SCArtworkCache"];
        [[NSFileManager defaultManager] createDirectoryAtPath:_tempCacheDir withIntermediateDirectories:YES attributes:nil error:nil];

        NSString *docsDir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) lastObject];
        _pinnedCacheDir = [docsDir stringByAppendingPathComponent:@"SCFavoriteArtwork"];
        [[NSFileManager defaultManager] createDirectoryAtPath:_pinnedCacheDir withIntermediateDirectories:YES attributes:nil error:nil];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleMemoryWarning:)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)handleMemoryWarning:(NSNotification *)note {
    [self.memoryCache removeAllObjects];
}

#pragma mark - Placeholder Artwork

- (UIImage *)placeholderArtwork {
    if (self.cachedPlaceholder) {
        return self.cachedPlaceholder;
    }

    CGSize size = CGSizeMake(300.0f, 300.0f);
    UIGraphicsBeginImageContextWithOptions(size, YES, 1.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();

    // Classic warm SoundCloud orange gradient background
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat colors[] = {
        1.00f, 0.45f, 0.08f, 1.0f,
        0.85f, 0.24f, 0.04f, 1.0f
    };
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, colors, NULL, 2);
    CGContextDrawLinearGradient(ctx, gradient, CGPointMake(0, 0), CGPointMake(0, size.height), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);

    // Subtle music note emblem in center
    [[UIColor colorWithWhite:1.0f alpha:0.92f] setFill];
    // Stem + bar + note heads
    CGRect stem1 = CGRectMake(122, 84, 14, 118);
    CGRect stem2 = CGRectMake(192, 70, 14, 116);
    CGContextFillRect(ctx, stem1);
    CGContextFillRect(ctx, stem2);

    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, 122, 84);
    CGContextAddLineToPoint(ctx, 206, 66);
    CGContextAddLineToPoint(ctx, 206, 90);
    CGContextAddLineToPoint(ctx, 122, 108);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);

    CGContextFillEllipseInRect(ctx, CGRectMake(92, 182, 46, 36));
    CGContextFillEllipseInRect(ctx, CGRectMake(162, 168, 46, 36));

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    self.cachedPlaceholder = img;
    return img;
}

#pragma mark - Cache Keys & Paths

- (NSString *)safeFileNameForTrack:(SCTrack *)track large:(BOOL)large {
    NSString *tid = track.trackId.length > 0 ? track.trackId : [NSString stringWithFormat:@"%lu", (unsigned long)[track.artworkURL hash]];
    NSMutableString *clean = [NSMutableString stringWithCapacity:tid.length];
    NSCharacterSet *allowed = [NSCharacterSet alphanumericCharacterSet];
    for (NSUInteger i = 0; i < tid.length; i++) {
        unichar c = [tid characterAtIndex:i];
        if ([allowed characterIsMember:c] || c == '_' || c == '-') {
            [clean appendFormat:@"%C", c];
        }
    }
    if (clean.length == 0) [clean appendString:@"track"];
    return [NSString stringWithFormat:@"%@_%@.jpg", clean, large ? @"lg" : @"sm"];
}

- (NSString *)cacheKeyForTrack:(SCTrack *)track large:(BOOL)large {
    return [self safeFileNameForTrack:track large:large];
}

- (NSString *)pinnedPathForTrack:(SCTrack *)track large:(BOOL)large {
    return [self.pinnedCacheDir stringByAppendingPathComponent:[self safeFileNameForTrack:track large:large]];
}

- (NSString *)tempPathForTrack:(SCTrack *)track large:(BOOL)large {
    return [self.tempCacheDir stringByAppendingPathComponent:[self safeFileNameForTrack:track large:large]];
}

- (UIImage *)cachedImageForTrack:(SCTrack *)track large:(BOOL)large {
    if (!track) return nil;
    NSString *key = [self cacheKeyForTrack:track large:large];
    UIImage *mem = [self.memoryCache objectForKey:key];
    if (mem) return mem;

    // Check pinned favorite artwork first, then temporary cache
    NSString *pinned = [self pinnedPathForTrack:track large:large];
    if ([[NSFileManager defaultManager] fileExistsAtPath:pinned]) {
        UIImage *disk = [UIImage imageWithContentsOfFile:pinned];
        if (disk) {
            [self.memoryCache setObject:disk forKey:key];
            return disk;
        }
    }

    NSString *temp = [self tempPathForTrack:track large:large];
    if ([[NSFileManager defaultManager] fileExistsAtPath:temp]) {
        UIImage *disk = [UIImage imageWithContentsOfFile:temp];
        if (disk) {
            [self.memoryCache setObject:disk forKey:key];
            return disk;
        }
    }

    // If requesting small image, allow fallback to already cached large image
    if (!large) {
        NSString *largeKey = [self cacheKeyForTrack:track large:YES];
        UIImage *largeMem = [self.memoryCache objectForKey:largeKey];
        if (largeMem) return largeMem;
    }

    return nil;
}

#pragma mark - Async Load

- (SCURLFetcher *)loadArtworkForTrack:(SCTrack *)track
                                large:(BOOL)large
                           completion:(SCImageCompletion)completion {
    if (!track) {
        if (completion) completion([self placeholderArtwork], YES);
        return nil;
    }

    UIImage *cached = [self cachedImageForTrack:track large:large];
    if (cached) {
        if (completion) completion(cached, YES);
        return nil;
    }

    NSURL *url = [[SCAPIClient sharedClient] artworkURLForTrack:track large:large];
    if (!url) {
        if (completion) completion([self placeholderArtwork], YES);
        return nil;
    }

    NSString *key = [self cacheKeyForTrack:track large:large];
    NSString *tempPath = [self tempPathForTrack:track large:large];
    CGFloat maxDim = large ? 500.0f : 160.0f;

    return [SCURLFetcher fetchURL:url headers:nil timeout:15.0 completion:^(NSData *data, NSInteger statusCode, NSError *error) {
        if (error || statusCode >= 400 || data.length == 0) {
            if (completion) completion([self placeholderArtwork], NO);
            return;
        }

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            UIImage *raw = [UIImage imageWithData:data];
            UIImage *processed = raw ? [SCImageLoader squareArtworkFromImage:raw maxDimension:maxDim] : nil;
            if (processed) {
                NSData *jpeg = UIImageJPEGRepresentation(processed, 0.85f);
                [jpeg writeToFile:tempPath atomically:YES];
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self.memoryCache setObject:processed forKey:key];
                    if (completion) completion(processed, NO);
                });
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion([self placeholderArtwork], NO);
                });
            }
        });
    }];
}

#pragma mark - Favorite Pinning

- (void)pinArtworkForFavoriteTrack:(SCTrack *)track {
    if (!track) return;
    [self loadArtworkForTrack:track large:YES completion:^(UIImage *image, BOOL fromCache) {
        if (!image || image == self.cachedPlaceholder) return;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            NSData *lgData = UIImageJPEGRepresentation(image, 0.85f);
            [lgData writeToFile:[self pinnedPathForTrack:track large:YES] atomically:YES];

            UIImage *sm = [SCImageLoader squareArtworkFromImage:image maxDimension:160.0f];
            NSData *smData = UIImageJPEGRepresentation(sm, 0.82f);
            [smData writeToFile:[self pinnedPathForTrack:track large:NO] atomically:YES];
        });
    }];
}

- (void)unpinArtworkForFavoriteTrack:(SCTrack *)track {
    if (!track) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:[self pinnedPathForTrack:track large:YES] error:nil];
    [fm removeItemAtPath:[self pinnedPathForTrack:track large:NO] error:nil];
}

#pragma mark - Resize Helper

+ (UIImage *)squareArtworkFromImage:(UIImage *)image maxDimension:(CGFloat)maxDimension {
    if (!image) return nil;
    CGSize srcSize = image.size;
    if (srcSize.width <= 0 || srcSize.height <= 0) return image;

    CGFloat side = MIN(srcSize.width, srcSize.height);
    CGFloat targetSide = MIN(side, maxDimension);
    if (targetSide < 60.0f) targetSide = maxDimension;

    CGRect drawRect;
    if (srcSize.width > srcSize.height) {
        CGFloat scale = targetSide / srcSize.height;
        CGFloat scaledW = srcSize.width * scale;
        drawRect = CGRectMake((targetSide - scaledW) * 0.5f, 0, scaledW, targetSide);
    } else {
        CGFloat scale = targetSide / srcSize.width;
        CGFloat scaledH = srcSize.height * scale;
        drawRect = CGRectMake(0, (targetSide - scaledH) * 0.5f, targetSide, scaledH);
    }

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(targetSide, targetSide), YES, 1.0f);
    [[UIColor blackColor] setFill];
    UIRectFill(CGRectMake(0, 0, targetSide, targetSide));
    [image drawInRect:drawRect];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result ?: image;
}

#pragma mark - Cache Cleanup

- (void)clearTemporaryCache {
    [self.memoryCache removeAllObjects];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *files = [fm contentsOfDirectoryAtPath:self.tempCacheDir error:nil];
    for (NSString *file in files) {
        [fm removeItemAtPath:[self.tempCacheDir stringByAppendingPathComponent:file] error:nil];
    }
}

- (unsigned long long)temporaryCacheSizeBytes {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *files = [fm contentsOfDirectoryAtPath:self.tempCacheDir error:nil];
    unsigned long long total = 0;
    for (NSString *file in files) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:[self.tempCacheDir stringByAppendingPathComponent:file] error:nil];
        total += [attrs fileSize];
    }
    return total;
}

@end
