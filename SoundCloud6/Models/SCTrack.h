//
//  SCTrack.h
//  SoundCloud6
//
//  iOS 6.1.3 SoundCloud Music Player
//

#import <Foundation/Foundation.h>

@interface SCTrack : NSObject <NSCopying>

@property (nonatomic, copy) NSString *trackId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, assign) NSTimeInterval duration; // seconds
@property (nonatomic, copy) NSString *artworkURL;      // high-res (t500x500)
@property (nonatomic, copy) NSString *smallArtworkURL; // list thumb (t300x300 / large)
@property (nonatomic, copy) NSString *permalinkURL;
@property (nonatomic, copy) NSString *transcodingURL;
@property (nonatomic, copy) NSString *streamProtocol;  // @"progressive" or @"hls"
@property (nonatomic, copy) NSString *trackAuthorization;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, assign) NSInteger playbackCount;
@property (nonatomic, strong) NSDate *favoritedAt;

+ (instancetype)trackFromSoundCloudJSON:(NSDictionary *)dict;
+ (instancetype)trackFromSavedDictionary:(NSDictionary *)dict;
- (NSDictionary *)toSavedDictionary;

- (NSString *)formattedDuration;
+ (NSString *)formatTime:(NSTimeInterval)seconds;
- (BOOL)isEqualToTrack:(SCTrack *)other;

@end
