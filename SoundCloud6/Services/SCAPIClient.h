//
//  SCAPIClient.h
//  SoundCloud6
//
//  Handles SoundCloud search, URL resolve, trending, auto client_id extraction,
//  stream URL resolution, and Proxy Relay mode for iOS 6.1.3.
//

#import <Foundation/Foundation.h>
#import "SCTrack.h"

@class SCURLFetcher;

typedef void (^SCTracksCompletion)(NSArray *tracks, NSError *error);
typedef void (^SCStreamURLCompletion)(NSURL *streamURL, NSError *error);
typedef void (^SCClientIDCompletion)(NSString *clientID, NSError *error);
typedef void (^SCConnectionTestCompletion)(BOOL success, NSString *message);

@interface SCAPIClient : NSObject

+ (instancetype)sharedClient;

- (SCURLFetcher *)searchTracksWithQuery:(NSString *)query
                                  limit:(NSUInteger)limit
                             completion:(SCTracksCompletion)completion;

- (SCURLFetcher *)resolveSoundCloudURL:(NSString *)urlString
                            completion:(SCTracksCompletion)completion;

- (SCURLFetcher *)fetchFeaturedTracksWithCompletion:(SCTracksCompletion)completion;

- (void)fetchStreamURLForTrack:(SCTrack *)track
                    completion:(SCStreamURLCompletion)completion;

- (void)refreshClientIDWithCompletion:(SCClientIDCompletion)completion;

- (void)testConnectionWithCompletion:(SCConnectionTestCompletion)completion;

// Returns the final URL to download artwork (routed through Proxy if Proxy Mode is enabled)
- (NSURL *)artworkURLForTrack:(SCTrack *)track large:(BOOL)large;

+ (NSString *)urlEncode:(NSString *)string;

@end
