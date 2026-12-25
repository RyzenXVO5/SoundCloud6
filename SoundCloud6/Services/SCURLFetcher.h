//
//  SCURLFetcher.h
//  SoundCloud6
//
//  iOS 6.1.3 NSURLConnection wrapper with cancellation, NSRunLoopCommonModes
//  (doesn't pause while scrolling), and optional legacy TLS trust handling.
//

#import <Foundation/Foundation.h>

typedef void (^SCURLFetcherCompletion)(NSData *data, NSInteger statusCode, NSError *error);

@interface SCURLFetcher : NSObject

+ (instancetype)fetchURL:(NSURL *)url
                 headers:(NSDictionary *)headers
                 timeout:(NSTimeInterval)timeout
              completion:(SCURLFetcherCompletion)completion;

- (void)cancel;

@end
