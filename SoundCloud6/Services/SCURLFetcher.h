//
//  SCURLFetcher.h
//  SoundCloud6
//
//  iOS 6.1.3 NSURLConnection wrapper with cancellation, NSRunLoopCommonModes
//  (doesn't pause while scrolling), Desktop User-Agent, redirect expansion,
//  and optional legacy TLS trust handling.
//

#import <Foundation/Foundation.h>

typedef void (^SCURLFetcherCompletion)(NSData *data, NSInteger statusCode, NSError *error);
typedef void (^SCRedirectCompletion)(NSURL *finalURL, NSError *error);

@interface SCURLFetcher : NSObject

+ (NSString *)defaultUserAgent;

+ (instancetype)fetchURL:(NSURL *)url
                 headers:(NSDictionary *)headers
                 timeout:(NSTimeInterval)timeout
              completion:(SCURLFetcherCompletion)completion;

// Follows HTTP redirects (e.g. on.soundcloud.com short links) and returns the final destination URL
+ (instancetype)resolveRedirectURL:(NSURL *)url
                           timeout:(NSTimeInterval)timeout
                        completion:(SCRedirectCompletion)completion;

- (void)cancel;

@end
