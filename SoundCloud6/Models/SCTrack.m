//
//  SCTrack.m
//  SoundCloud6
//

#import "SCTrack.h"
#import <math.h>

static NSString *SCSafeString(id value) {
    if ([value isKindOfClass:[NSString class]]) {
        return (NSString *)value;
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        return [(NSNumber *)value stringValue];
    }
    return nil;
}

static NSString *SCArtworkVariant(NSString *urlString, NSString *variant) {
    if (urlString.length == 0) {
        return nil;
    }
    NSArray *tokens = @[@"-large.", @"-t500x500.", @"-t300x300.", @"-badge.", @"-small.", @"-tiny.", @"-crop."];
    for (NSString *token in tokens) {
        NSRange range = [urlString rangeOfString:token];
        if (range.location != NSNotFound) {
            NSString *replacement = [NSString stringWithFormat:@"-%@.", variant];
            return [urlString stringByReplacingCharactersInRange:range withString:replacement];
        }
    }
    return urlString;
}

@implementation SCTrack

+ (instancetype)trackFromSoundCloudJSON:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return nil;
    }

    SCTrack *track = [[SCTrack alloc] init];
    track.trackId = SCSafeString(dict[@"id"]);
    track.title = SCSafeString(dict[@"title"]);
    if (track.title.length == 0) {
        track.title = @"Không có tiêu đề";
    }

    // Artist can come from user.username (API v2) or flat "artist" (Relay proxy)
    NSDictionary *user = [dict[@"user"] isKindOfClass:[NSDictionary class]] ? dict[@"user"] : nil;
    NSString *artist = SCSafeString(dict[@"artist"]);
    if (artist.length == 0 && user) {
        artist = SCSafeString(user[@"username"]);
    }
    if (artist.length == 0) {
        artist = @"SoundCloud Artist";
    }
    track.artist = artist;

    // Duration: API v2 uses milliseconds, relay may provide duration_ms or duration (seconds)
    id durationMsObj = dict[@"duration_ms"] ?: dict[@"duration"];
    if ([durationMsObj respondsToSelector:@selector(doubleValue)]) {
        double raw = [durationMsObj doubleValue];
        // SoundCloud API v2 duration is in milliseconds (usually > 1000 for tracks >= 1s)
        if (dict[@"duration_sec"] && [dict[@"duration_sec"] respondsToSelector:@selector(doubleValue)]) {
            track.duration = [dict[@"duration_sec"] doubleValue];
        } else if (raw > 10000.0 || dict[@"duration_ms"] != nil) {
            track.duration = raw / 1000.0;
        } else {
            track.duration = raw;
        }
    }

    // Artwork URL (fallback to user's avatar_url if track has no artwork)
    NSString *rawArtwork = SCSafeString(dict[@"artwork_url"]);
    if (rawArtwork.length == 0 && user) {
        rawArtwork = SCSafeString(user[@"avatar_url"]);
    }
    if (rawArtwork.length > 0) {
        track.artworkURL = SCArtworkVariant(rawArtwork, @"t500x500");
        track.smallArtworkURL = SCArtworkVariant(rawArtwork, @"t300x300");
    }

    track.permalinkURL = SCSafeString(dict[@"permalink_url"]);
    track.trackAuthorization = SCSafeString(dict[@"track_authorization"]);
    track.genre = SCSafeString(dict[@"genre"]);

    id playCount = dict[@"playback_count"];
    if ([playCount respondsToSelector:@selector(integerValue)]) {
        track.playbackCount = [playCount integerValue];
    }

    // Pick best iOS 6 compatible transcoding:
    // Priority 1: progressive audio/mpeg (MP3 — best seeking & compatibility on iOS 6 AVPlayer)
    // Priority 2: hls audio/mpeg (classic MP3 HLS — NOT audio/mpegurl abr_sq which fails without auth)
    // Priority 3: hls audio/mp4 (AAC-LC fMP4 — transmuxed on-the-fly to ADTS .aac HLS v3 for iOS 6!)
    // Avoid audio/ogg (Opus) and audio/mpegurl (abr_sq).
    NSDictionary *media = [dict[@"media"] isKindOfClass:[NSDictionary class]] ? dict[@"media"] : nil;
    NSArray *transcodings = [media[@"transcodings"] isKindOfClass:[NSArray class]] ? media[@"transcodings"] : nil;

    NSString *bestProgressiveURL = nil;
    NSString *bestHlsMpegURL = nil;
    NSString *bestHlsAacHQURL = nil;
    NSString *bestHlsAacURL = nil;
    NSString *fallbackURL = nil;
    NSString *fallbackProtocol = nil;

    for (NSDictionary *tc in transcodings) {
        if (![tc isKindOfClass:[NSDictionary class]]) continue;
        NSString *tcURL = SCSafeString(tc[@"url"]);
        if (tcURL.length == 0) continue;

        NSDictionary *fmt = [tc[@"format"] isKindOfClass:[NSDictionary class]] ? tc[@"format"] : nil;
        NSString *protocol = [SCSafeString(fmt[@"protocol"]) lowercaseString];
        NSString *mimeType = [SCSafeString(fmt[@"mime_type"]) lowercaseString];
        NSString *preset   = [SCSafeString(tc[@"preset"]) lowercaseString];

        BOOL isMpegUrl = (mimeType && [mimeType rangeOfString:@"mpegurl"].location != NSNotFound);
        BOOL isMpegAudio = (mimeType && !isMpegUrl && [mimeType rangeOfString:@"mpeg"].location != NSNotFound);
        BOOL isAacMp4 = (mimeType && ([mimeType rangeOfString:@"mp4"].location != NSNotFound ||
                                      [mimeType rangeOfString:@"aac"].location != NSNotFound));
        BOOL isOgg = (mimeType && ([mimeType rangeOfString:@"ogg"].location != NSNotFound ||
                                   [mimeType rangeOfString:@"opus"].location != NSNotFound));

        if ([protocol isEqualToString:@"progressive"] && (isMpegAudio || isAacMp4)) {
            bestProgressiveURL = tcURL;
            break;
        } else if ([protocol isEqualToString:@"hls"] && isMpegAudio && !bestHlsMpegURL) {
            bestHlsMpegURL = tcURL;
        } else if ([protocol isEqualToString:@"hls"] && isAacMp4) {
            if (preset && [preset rangeOfString:@"160"].location != NSNotFound && !bestHlsAacHQURL) {
                bestHlsAacHQURL = tcURL;
            } else if (!bestHlsAacURL) {
                bestHlsAacURL = tcURL;
            }
        } else if (!isOgg && !isMpegUrl && !fallbackURL) {
            fallbackURL = tcURL;
            fallbackProtocol = protocol ?: @"progressive";
        }
    }

    if (bestProgressiveURL) {
        track.transcodingURL = bestProgressiveURL;
        track.streamProtocol = @"progressive";
    } else if (bestHlsMpegURL) {
        track.transcodingURL = bestHlsMpegURL;
        track.streamProtocol = @"hls";
    } else if (bestHlsAacHQURL) {
        track.transcodingURL = bestHlsAacHQURL;
        track.streamProtocol = @"hls";
    } else if (bestHlsAacURL) {
        track.transcodingURL = bestHlsAacURL;
        track.streamProtocol = @"hls";
    } else if (fallbackURL) {
        track.transcodingURL = fallbackURL;
        track.streamProtocol = fallbackProtocol;
    } else {
        track.transcodingURL = SCSafeString(dict[@"transcoding_url"]);
        track.streamProtocol = SCSafeString(dict[@"stream_protocol"]) ?: @"progressive";
    }

    if (track.trackId.length == 0 && track.permalinkURL.length == 0) {
        return nil;
    }
    if (track.trackId.length == 0) {
        track.trackId = [NSString stringWithFormat:@"url_%lu", (unsigned long)[track.permalinkURL hash]];
    }

    return track;
}

+ (instancetype)trackFromSavedDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    SCTrack *track = [[SCTrack alloc] init];
    track.trackId = SCSafeString(dict[@"trackId"]);
    track.title = SCSafeString(dict[@"title"]) ?: @"Không có tiêu đề";
    track.artist = SCSafeString(dict[@"artist"]) ?: @"SoundCloud Artist";
    track.duration = [dict[@"duration"] respondsToSelector:@selector(doubleValue)] ? [dict[@"duration"] doubleValue] : 0;
    track.artworkURL = SCSafeString(dict[@"artworkURL"]);
    track.smallArtworkURL = SCSafeString(dict[@"smallArtworkURL"]) ?: track.artworkURL;
    track.permalinkURL = SCSafeString(dict[@"permalinkURL"]);
    track.transcodingURL = SCSafeString(dict[@"transcodingURL"]);
    track.streamProtocol = SCSafeString(dict[@"streamProtocol"]) ?: @"progressive";
    track.trackAuthorization = SCSafeString(dict[@"trackAuthorization"]);
    track.genre = SCSafeString(dict[@"genre"]);
    track.playbackCount = [dict[@"playbackCount"] respondsToSelector:@selector(integerValue)] ? [dict[@"playbackCount"] integerValue] : 0;
    if ([dict[@"favoritedAt"] respondsToSelector:@selector(doubleValue)]) {
        track.favoritedAt = [NSDate dateWithTimeIntervalSince1970:[dict[@"favoritedAt"] doubleValue]];
    }
    if (track.trackId.length == 0) {
        return nil;
    }
    return track;
}

- (NSDictionary *)toSavedDictionary {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    if (self.trackId) dict[@"trackId"] = self.trackId;
    if (self.title) dict[@"title"] = self.title;
    if (self.artist) dict[@"artist"] = self.artist;
    dict[@"duration"] = @(self.duration);
    if (self.artworkURL) dict[@"artworkURL"] = self.artworkURL;
    if (self.smallArtworkURL) dict[@"smallArtworkURL"] = self.smallArtworkURL;
    if (self.permalinkURL) dict[@"permalinkURL"] = self.permalinkURL;
    if (self.transcodingURL) dict[@"transcodingURL"] = self.transcodingURL;
    if (self.streamProtocol) dict[@"streamProtocol"] = self.streamProtocol;
    if (self.trackAuthorization) dict[@"trackAuthorization"] = self.trackAuthorization;
    if (self.genre) dict[@"genre"] = self.genre;
    dict[@"playbackCount"] = @(self.playbackCount);
    if (self.favoritedAt) {
        dict[@"favoritedAt"] = @([self.favoritedAt timeIntervalSince1970]);
    }
    return dict;
}

- (NSString *)formattedDuration {
    return [SCTrack formatTime:self.duration];
}

+ (NSString *)formatTime:(NSTimeInterval)seconds {
    if (isnan(seconds) || isinf(seconds) || seconds < 0) {
        return @"0:00";
    }
    NSInteger totalSeconds = (NSInteger)round(seconds);
    NSInteger hours = totalSeconds / 3600;
    NSInteger mins = (totalSeconds % 3600) / 60;
    NSInteger secs = totalSeconds % 60;
    if (hours > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)hours, (long)mins, (long)secs];
    }
    return [NSString stringWithFormat:@"%ld:%02ld", (long)mins, (long)secs];
}

- (BOOL)isEqualToTrack:(SCTrack *)other {
    if (![other isKindOfClass:[SCTrack class]]) {
        return NO;
    }
    if (self.trackId.length > 0 && other.trackId.length > 0) {
        return [self.trackId isEqualToString:other.trackId];
    }
    if (self.permalinkURL.length > 0 && other.permalinkURL.length > 0) {
        return [self.permalinkURL isEqualToString:other.permalinkURL];
    }
    return NO;
}

- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:[SCTrack class]]) return NO;
    return [self isEqualToTrack:(SCTrack *)object];
}

- (NSUInteger)hash {
    return self.trackId ? [self.trackId hash] : [self.permalinkURL hash];
}

- (id)copyWithZone:(NSZone *)zone {
    SCTrack *copy = [[SCTrack allocWithZone:zone] init];
    copy.trackId = [self.trackId copy];
    copy.title = [self.title copy];
    copy.artist = [self.artist copy];
    copy.duration = self.duration;
    copy.artworkURL = [self.artworkURL copy];
    copy.smallArtworkURL = [self.smallArtworkURL copy];
    copy.permalinkURL = [self.permalinkURL copy];
    copy.transcodingURL = [self.transcodingURL copy];
    copy.streamProtocol = [self.streamProtocol copy];
    copy.trackAuthorization = [self.trackAuthorization copy];
    copy.genre = [self.genre copy];
    copy.playbackCount = self.playbackCount;
    copy.favoritedAt = self.favoritedAt;
    return copy;
}

@end
