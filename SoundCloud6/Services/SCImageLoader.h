//
//  SCImageLoader.h
//  SoundCloud6
//
//  Async artwork downloader + NSCache + Disk cache + Pinned Favorite artwork cache.
//  Ensures crisp square images safe for iPhone 4s RAM and iOS 6 Lock Screen.
//

#import <UIKit/UIKit.h>
#import "SCTrack.h"

@class SCURLFetcher;

typedef void (^SCImageCompletion)(UIImage *image, BOOL fromCache);

@interface SCImageLoader : NSObject

+ (instancetype)sharedLoader;

- (UIImage *)placeholderArtwork;

// Check synchronous memory/disk cache before triggering async fetch
- (UIImage *)cachedImageForTrack:(SCTrack *)track large:(BOOL)large;

// Download or return cached artwork
- (SCURLFetcher *)loadArtworkForTrack:(SCTrack *)track
                                large:(BOOL)large
                           completion:(SCImageCompletion)completion;

// Pin / unpin artwork into Documents/SCFavoriteArtwork so Favorites load offline instantly
- (void)pinArtworkForFavoriteTrack:(SCTrack *)track;
- (void)unpinArtworkForFavoriteTrack:(SCTrack *)track;

// Utility to produce a square, memory-safe UIImage for MPNowPlayingInfoCenter Lock Screen
+ (UIImage *)squareArtworkFromImage:(UIImage *)image maxDimension:(CGFloat)maxDimension;

- (void)clearTemporaryCache;
- (unsigned long long)temporaryCacheSizeBytes;

@end
