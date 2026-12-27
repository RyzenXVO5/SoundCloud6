//
//  SCAPIClient.m
//  SoundCloud6
//

#import "SCAPIClient.h"
#import "SCConfig.h"
#import "SCURLFetcher.h"

static NSString *const kSoundCloudAPIBase = @"https://api-v2.soundcloud.com";

@interface SCAPIClient ()
@property (nonatomic, assign) BOOL isRefreshingClientID;
@property (nonatomic, strong) NSMutableArray *pendingClientIDCallbacks;
@end

@implementation SCAPIClient

+ (instancetype)sharedClient {
    static SCAPIClient *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[SCAPIClient alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        _pendingClientIDCallbacks = [NSMutableArray array];
    }
    return self;
}

#pragma mark - Helpers

+ (NSString *)urlEncode:(NSString *)string {
    if (!string) return @"";
    CFStringRef encoded = CFURLCreateStringByAddingPercentEscapes(
        kCFAllocatorDefault,
        (__bridge CFStringRef)string,
        NULL,
        CFSTR(":/?#[]@!$&'()*+,;=% "),
        kCFStringEncodingUTF8
    );
    return (__bridge_transfer NSString *)encoded ?: @"";
}

- (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message {
    return [NSError errorWithDomain:@"SCAPIClient"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: (message ?: @"Lỗi kết nối SoundCloud.")}];
}

+ (NSString *)normalizeSoundCloudURL:(NSString *)rawInput {
    if (rawInput.length == 0) return @"";
    NSString *text = [rawInput stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    // Extract URL if user pasted share text like "Listen to X on #SoundCloud https://on.soundcloud.com/..."
    NSRegularExpression *urlRegex = [NSRegularExpression regularExpressionWithPattern:@"https?://[^\\s\"'<>]+"
                                                                              options:NSRegularExpressionCaseInsensitive
                                                                                error:nil];
    NSTextCheckingResult *urlMatch = [urlRegex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (urlMatch) {
        text = [text substringWithRange:urlMatch.range];
    } else if (![text hasPrefix:@"http://"] && ![text hasPrefix:@"https://"]) {
        text = [@"https://" stringByAppendingString:text];
    }

    // Normalize mobile/www hosts to soundcloud.com because /resolve returns 404 on m.soundcloud.com
    text = [text stringByReplacingOccurrencesOfString:@"http://m.soundcloud.com/" withString:@"https://soundcloud.com/" options:NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
    text = [text stringByReplacingOccurrencesOfString:@"https://m.soundcloud.com/" withString:@"https://soundcloud.com/" options:NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
    text = [text stringByReplacingOccurrencesOfString:@"http://mobile.soundcloud.com/" withString:@"https://soundcloud.com/" options:NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
    text = [text stringByReplacingOccurrencesOfString:@"https://mobile.soundcloud.com/" withString:@"https://soundcloud.com/" options:NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
    text = [text stringByReplacingOccurrencesOfString:@"http://www.soundcloud.com/" withString:@"https://soundcloud.com/" options:NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
    text = [text stringByReplacingOccurrencesOfString:@"https://www.soundcloud.com/" withString:@"https://soundcloud.com/" options:NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
    if ([text hasPrefix:@"http://soundcloud.com/"]) {
        text = [@"https://" stringByAppendingString:[text substringFromIndex:7]];
    }

    // Strip fragment (#...) and tracking query params (?si=...&utm_...) unless secret_token is present
    NSRange hashRange = [text rangeOfString:@"#"];
    if (hashRange.location != NSNotFound) {
        text = [text substringToIndex:hashRange.location];
    }
    NSRange qRange = [text rangeOfString:@"?"];
    if (qRange.location != NSNotFound &&
        [text rangeOfString:@"secret_token=" options:NSCaseInsensitiveSearch].location == NSNotFound) {
        text = [text substringToIndex:qRange.location];
    }
    return text;
}

- (NSString *)friendlyMessageForError:(NSError *)error statusCode:(NSInteger)statusCode {
    if (error) {
        if ([error.domain isEqualToString:NSURLErrorDomain]) {
            if (error.code == NSURLErrorSecureConnectionFailed ||
                error.code == NSURLErrorServerCertificateUntrusted ||
                error.code == NSURLErrorServerCertificateHasUnknownRoot ||
                error.code == NSURLErrorServerCertificateHasBadDate) {
                return [NSString stringWithFormat:@"Lỗi SSL/TLS trên iOS 6.1.3 (mã %ld). Hãy bật Chế độ Proxy trong Cài đặt và chạy sc_relay trên máy tính.", (long)error.code];
            }
            if (error.code == NSURLErrorCannotConnectToHost || error.code == NSURLErrorTimedOut) {
                if ([SCConfig sharedConfig].isProxyConfiguredAndEnabled) {
                    return @"Không thể kết nối tới máy chủ Proxy. Hãy kiểm tra IP trong Cài đặt và đảm bảo sc_relay đang chạy trên máy tính.";
                }
                return [NSString stringWithFormat:@"Không thể kết nối tới SoundCloud (mã %ld). Hãy thử bật Chế độ Proxy trong Cài đặt.", (long)error.code];
            }
            if (error.code == NSURLErrorNotConnectedToInternet) {
                return @"Thiết bị chưa có kết nối Internet.";
            }
        }
        return [NSString stringWithFormat:@"%@ (%@ %ld)", error.localizedDescription ?: @"Lỗi mạng không xác định.", error.domain ?: @"ERR", (long)error.code];
    }
    if (statusCode == 401 || statusCode == 403) {
        return @"SoundCloud từ chối client_id (401/403). Hãy thử làm mới client_id hoặc dùng Chế độ Proxy.";
    }
    if (statusCode == 404) {
        return @"Không tìm thấy bài hát hoặc đường dẫn SoundCloud.";
    }
    if (statusCode >= 500) {
        return [NSString stringWithFormat:@"Máy chủ gặp sự cố (HTTP %ld).", (long)statusCode];
    }
    return [NSString stringWithFormat:@"Yêu cầu thất bại (HTTP %ld).", (long)statusCode];
}

- (NSArray *)parseTracksFromJSONData:(NSData *)data error:(NSError **)outError {
    if (data.length == 0) {
        if (outError) *outError = [self errorWithCode:-10 message:@"Phản hồi rỗng từ máy chủ."];
        return nil;
    }
    NSError *jsonError = nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
    if (jsonError || !json) {
        if (outError) *outError = jsonError ?: [self errorWithCode:-11 message:@"Dữ liệu JSON không hợp lệ."];
        return nil;
    }

    NSMutableArray *results = [NSMutableArray array];
    if ([json isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)json;
        if (dict[@"error"] && !dict[@"tracks"] && !dict[@"collection"] && !dict[@"id"]) {
            if (outError) *outError = [self errorWithCode:-12 message:[dict[@"error"] description]];
            return nil;
        }
        NSArray *list = nil;
        if ([dict[@"tracks"] isKindOfClass:[NSArray class]]) {
            list = dict[@"tracks"];
        } else if ([dict[@"collection"] isKindOfClass:[NSArray class]]) {
            list = dict[@"collection"];
        }
        if (list) {
            for (id item in list) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *trackDict = item;
                if ([item[@"track"] isKindOfClass:[NSDictionary class]]) {
                    trackDict = item[@"track"];
                }
                SCTrack *track = [SCTrack trackFromSoundCloudJSON:trackDict];
                if (track) [results addObject:track];
            }
        } else if (dict[@"id"] || dict[@"title"]) {
            SCTrack *single = [SCTrack trackFromSoundCloudJSON:dict];
            if (single) [results addObject:single];
        }
    } else if ([json isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)json) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            SCTrack *track = [SCTrack trackFromSoundCloudJSON:item];
            if (track) [results addObject:track];
        }
    }
    return results;
}

#pragma mark - Artwork URL

- (NSURL *)artworkURLForTrack:(SCTrack *)track large:(BOOL)large {
    if (!track) return nil;
    NSString *rawURL = large ? (track.artworkURL ?: track.smallArtworkURL) : (track.smallArtworkURL ?: track.artworkURL);
    if (rawURL.length == 0) return nil;

    SCConfig *cfg = [SCConfig sharedConfig];
    if (cfg.isProxyConfiguredAndEnabled) {
        NSString *base = [cfg normalizedProxyBaseURL];
        NSString *encoded = [SCAPIClient urlEncode:rawURL];
        NSString *proxyImg = [NSString stringWithFormat:@"%@/api/artwork?url=%@", base, encoded];
        return [NSURL URLWithString:proxyImg];
    }
    return [NSURL URLWithString:rawURL];
}

#pragma mark - Client ID Extraction (Direct Mode)

- (void)ensureClientIDWithCompletion:(SCClientIDCompletion)completion {
    SCConfig *cfg = [SCConfig sharedConfig];
    NSString *existing = [cfg effectiveClientID];
    if (existing.length > 0) {
        if (completion) completion(existing, nil);
        return;
    }
    [self refreshClientIDWithCompletion:completion];
}

- (void)refreshClientIDWithCompletion:(SCClientIDCompletion)completion {
    SCConfig *cfg = [SCConfig sharedConfig];
    if (cfg.customClientID.length > 0) {
        if (completion) completion(cfg.customClientID, nil);
        return;
    }

    if (completion) {
        [self.pendingClientIDCallbacks addObject:[completion copy]];
    }
    if (self.isRefreshingClientID) {
        return;
    }
    self.isRefreshingClientID = YES;

    NSURL *homeURL = [NSURL URLWithString:@"https://soundcloud.com/"];
    [SCURLFetcher fetchURL:homeURL headers:nil timeout:20.0 completion:^(NSData *data, NSInteger statusCode, NSError *error) {
        if (error || statusCode >= 400 || data.length == 0) {
            NSString *msg = [self friendlyMessageForError:error statusCode:statusCode];
            [self finishClientIDRefresh:nil error:[self errorWithCode:statusCode ?: -1 message:msg]];
            return;
        }
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!html) {
            html = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        }
        NSArray *scriptURLs = [self extractAssetScriptURLsFromHTML:html];
        if (scriptURLs.count == 0) {
            [self finishClientIDRefresh:nil error:[self errorWithCode:-20 message:@"Không tìm thấy script SoundCloud để lấy client_id. Hãy dùng Chế độ Proxy hoặc nhập client_id thủ công."]];
            return;
        }
        // Check from the last asset script backwards (SoundCloud puts client_id near the end)
        NSMutableArray *reversed = [NSMutableArray array];
        for (id item in [scriptURLs reverseObjectEnumerator]) {
            [reversed addObject:item];
        }
        [self scanScriptURLsForClientID:reversed index:0];
    }];
}

- (NSArray *)extractAssetScriptURLsFromHTML:(NSString *)html {
    if (html.length == 0) return @[];
    NSError *regexError = nil;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"https://a-v2\\.sndcdn\\.com/assets/[^\"'\\s]+\\.js"
                                                                           options:NSRegularExpressionCaseInsensitive
                                                                             error:&regexError];
    if (!regex) return @[];
    NSArray *matches = [regex matchesInString:html options:0 range:NSMakeRange(0, html.length)];
    NSMutableArray *urls = [NSMutableArray array];
    for (NSTextCheckingResult *match in matches) {
        NSString *u = [html substringWithRange:match.range];
        if (![urls containsObject:u]) {
            [urls addObject:u];
        }
    }
    return urls;
}

- (void)scanScriptURLsForClientID:(NSArray *)urls index:(NSUInteger)idx {
    if (idx >= urls.count || idx >= 8) {
        [self finishClientIDRefresh:nil error:[self errorWithCode:-21 message:@"Không thể trích xuất client_id từ SoundCloud. Vui lòng bật Chế độ Proxy trong Cài đặt."]];
        return;
    }

    NSURL *jsURL = [NSURL URLWithString:urls[idx]];
    [SCURLFetcher fetchURL:jsURL headers:nil timeout:20.0 completion:^(NSData *data, NSInteger statusCode, NSError *error) {
        if (!error && statusCode < 400 && data.length > 0) {
            NSString *js = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (!js) js = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
            NSString *cid = [self extractClientIDFromJS:js];
            if (cid.length >= 16) {
                [SCConfig sharedConfig].cachedClientID = cid;
                [self finishClientIDRefresh:cid error:nil];
                return;
            }
        }
        [self scanScriptURLsForClientID:urls index:(idx + 1)];
    }];
}

- (NSString *)extractClientIDFromJS:(NSString *)js {
    if (js.length == 0) return nil;
    NSArray *patterns = @[
        @"client_id\\s*:\\s*\"([a-zA-Z0-9]{20,40})\"" ,
        @"client_id\\s*:\\s*'([a-zA-Z0-9]{20,40})'",
        @"client_id=([a-zA-Z0-9]{20,40})"
    ];
    for (NSString *pattern in patterns) {
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
        NSTextCheckingResult *match = [regex firstMatchInString:js options:0 range:NSMakeRange(0, js.length)];
        if (match && match.numberOfRanges > 1) {
            return [js substringWithRange:[match rangeAtIndex:1]];
        }
    }
    return nil;
}

- (void)finishClientIDRefresh:(NSString *)clientID error:(NSError *)error {
    self.isRefreshingClientID = NO;
    NSArray *callbacks = [self.pendingClientIDCallbacks copy];
    [self.pendingClientIDCallbacks removeAllObjects];
    for (SCClientIDCompletion cb in callbacks) {
        cb(clientID, error);
    }
}

#pragma mark - Search Tracks

- (SCURLFetcher *)searchTracksWithQuery:(NSString *)query
                                  limit:(NSUInteger)limit
                             completion:(SCTracksCompletion)completion {
    NSString *trimmed = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        if (completion) completion(@[], nil);
        return nil;
    }

    if (limit == 0) limit = 25;
    SCConfig *cfg = [SCConfig sharedConfig];

    if (cfg.isProxyConfiguredAndEnabled) {
        NSString *urlStr = [NSString stringWithFormat:@"%@/api/search?q=%@&limit=%lu",
                            [cfg normalizedProxyBaseURL],
                            [SCAPIClient urlEncode:trimmed],
                            (unsigned long)limit];
        return [SCURLFetcher fetchURL:[NSURL URLWithString:urlStr] headers:nil timeout:20.0 completion:^(NSData *data, NSInteger statusCode, NSError *error) {
            if (error || statusCode >= 400) {
                if (completion) completion(nil, [self errorWithCode:statusCode ?: -1 message:[self friendlyMessageForError:error statusCode:statusCode]]);
                return;
            }
            NSError *parseErr = nil;
            NSArray *tracks = [self parseTracksFromJSONData:data error:&parseErr];
            if (completion) completion(tracks, parseErr);
        }];
    }

    // Direct Mode
    [self directSearchWithQuery:trimmed limit:limit allowRetry:YES completion:completion];
    return nil;
}

- (void)directSearchWithQuery:(NSString *)query
                        limit:(NSUInteger)limit
                   allowRetry:(BOOL)allowRetry
                   completion:(SCTracksCompletion)completion {
    [self ensureClientIDWithCompletion:^(NSString *clientID, NSError *error) {
        if (error || clientID.length == 0) {
            if (completion) completion(nil, error);
            return;
        }
        NSString *urlStr = [NSString stringWithFormat:@"%@/search/tracks?q=%@&client_id=%@&limit=%lu&linked_partitioning=1",
                            kSoundCloudAPIBase,
                            [SCAPIClient urlEncode:query],
                            [SCAPIClient urlEncode:clientID],
                            (unsigned long)limit];
        [SCURLFetcher fetchURL:[NSURL URLWithString:urlStr] headers:nil timeout:20.0 completion:^(NSData *data, NSInteger statusCode, NSError *fetchErr) {
            if ((statusCode == 401 || statusCode == 403) && allowRetry && [SCConfig sharedConfig].customClientID.length == 0) {
                [SCConfig sharedConfig].cachedClientID = @"";
                [self directSearchWithQuery:query limit:limit allowRetry:NO completion:completion];
                return;
            }
            if (fetchErr || statusCode >= 400) {
                if (completion) completion(nil, [self errorWithCode:statusCode ?: -1 message:[self friendlyMessageForError:fetchErr statusCode:statusCode]]);
                return;
            }
            NSError *parseErr = nil;
            NSArray *tracks = [self parseTracksFromJSONData:data error:&parseErr];
            if (completion) completion(tracks, parseErr);
        }];
    }];
}

#pragma mark - Resolve SoundCloud URL

- (SCURLFetcher *)resolveSoundCloudURL:(NSString *)urlString completion:(SCTracksCompletion)completion {
    NSString *normalized = [SCAPIClient normalizeSoundCloudURL:urlString];
    if (normalized.length == 0) {
        if (completion) completion(nil, [self errorWithCode:-2 message:@"Vui lòng nhập đường dẫn SoundCloud."]);
        return nil;
    }

    SCConfig *cfg = [SCConfig sharedConfig];
    if (cfg.isProxyConfiguredAndEnabled) {
        NSString *proxyURL = [NSString stringWithFormat:@"%@/api/resolve?url=%@",
                              [cfg normalizedProxyBaseURL],
                              [SCAPIClient urlEncode:normalized]];
        return [SCURLFetcher fetchURL:[NSURL URLWithString:proxyURL] headers:nil timeout:25.0 completion:^(NSData *data, NSInteger statusCode, NSError *error) {
            if (error || statusCode >= 400) {
                if (completion) completion(nil, [self errorWithCode:statusCode ?: -1 message:[self friendlyMessageForError:error statusCode:statusCode]]);
                return;
            }
            NSError *parseErr = nil;
            NSArray *tracks = [self parseTracksFromJSONData:data error:&parseErr];
            if (completion) completion(tracks, parseErr);
        }];
    }

    // Expand on.soundcloud.com / snd.sc short links before calling /resolve in Direct Mode
    if ([normalized rangeOfString:@"on.soundcloud.com" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [normalized rangeOfString:@"snd.sc" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return [SCURLFetcher resolveRedirectURL:[NSURL URLWithString:normalized] timeout:15.0 completion:^(NSURL *finalURL, NSError *err) {
            NSString *expanded = finalURL ? [SCAPIClient normalizeSoundCloudURL:finalURL.absoluteString] : normalized;
            [self directResolveURL:expanded allowRetry:YES completion:completion];
        }];
    }

    [self directResolveURL:normalized allowRetry:YES completion:completion];
    return nil;
}

- (void)directResolveURL:(NSString *)urlString allowRetry:(BOOL)allowRetry completion:(SCTracksCompletion)completion {
    [self ensureClientIDWithCompletion:^(NSString *clientID, NSError *error) {
        if (error || clientID.length == 0) {
            if (completion) completion(nil, error);
            return;
        }
        NSString *resolveStr = [NSString stringWithFormat:@"%@/resolve?url=%@&client_id=%@",
                                kSoundCloudAPIBase,
                                [SCAPIClient urlEncode:urlString],
                                [SCAPIClient urlEncode:clientID]];
        [SCURLFetcher fetchURL:[NSURL URLWithString:resolveStr] headers:nil timeout:20.0 completion:^(NSData *data, NSInteger statusCode, NSError *fetchErr) {
            if ((statusCode == 401 || statusCode == 403) && allowRetry && [SCConfig sharedConfig].customClientID.length == 0) {
                [SCConfig sharedConfig].cachedClientID = @"";
                [self directResolveURL:urlString allowRetry:NO completion:completion];
                return;
            }
            if (fetchErr || statusCode >= 400) {
                if (completion) completion(nil, [self errorWithCode:statusCode ?: -1 message:[self friendlyMessageForError:fetchErr statusCode:statusCode]]);
                return;
            }
            NSError *parseErr = nil;
            NSArray *tracks = [self parseTracksFromJSONData:data error:&parseErr];
            if (completion) completion(tracks, parseErr);
        }];
    }];
}

#pragma mark - Featured / Trending

- (SCURLFetcher *)fetchFeaturedTracksWithCompletion:(SCTracksCompletion)completion {
    SCConfig *cfg = [SCConfig sharedConfig];
    if (cfg.isProxyConfiguredAndEnabled) {
        NSString *urlStr = [NSString stringWithFormat:@"%@/api/charts?limit=25", [cfg normalizedProxyBaseURL]];
        return [SCURLFetcher fetchURL:[NSURL URLWithString:urlStr] headers:nil timeout:20.0 completion:^(NSData *data, NSInteger statusCode, NSError *error) {
            if (error || statusCode >= 400) {
                if (completion) completion(nil, [self errorWithCode:statusCode ?: -1 message:[self friendlyMessageForError:error statusCode:statusCode]]);
                return;
            }
            NSError *parseErr = nil;
            NSArray *tracks = [self parseTracksFromJSONData:data error:&parseErr];
            if (completion) completion(tracks, parseErr);
        }];
    }

    // Direct Mode: try SoundCloud charts, fallback to search "lofi chill"
    [self ensureClientIDWithCompletion:^(NSString *clientID, NSError *error) {
        if (error || clientID.length == 0) {
            if (completion) completion(nil, error);
            return;
        }
        NSString *urlStr = [NSString stringWithFormat:@"%@/charts?kind=trending&genre=soundcloud%%3Agenres%%3Aall-music&client_id=%@&limit=25",
                            kSoundCloudAPIBase,
                            [SCAPIClient urlEncode:clientID]];
        [SCURLFetcher fetchURL:[NSURL URLWithString:urlStr] headers:nil timeout:20.0 completion:^(NSData *data, NSInteger statusCode, NSError *fetchErr) {
            if (!fetchErr && statusCode < 400 && data.length > 0) {
                NSError *parseErr = nil;
                NSArray *tracks = [self parseTracksFromJSONData:data error:&parseErr];
                if (tracks.count > 0) {
                    if (completion) completion(tracks, nil);
                    return;
                }
            }
            // Fallback search if charts endpoint is unavailable
            [self directSearchWithQuery:@"chill acoustic" limit:20 allowRetry:NO completion:completion];
        }];
    }];
    return nil;
}

#pragma mark - Stream URL Resolution

- (void)fetchStreamURLForTrack:(SCTrack *)track completion:(SCStreamURLCompletion)completion {
    if (!track) {
        if (completion) completion(nil, [self errorWithCode:-1 message:@"Bài hát không hợp lệ."]);
        return;
    }

    SCConfig *cfg = [SCConfig sharedConfig];
    if (cfg.isProxyConfiguredAndEnabled) {
        // iOS 6 AVPlayer expects .m3u8 extension for HLS playlists and .mp3/.aac for progressive streams
        NSString *endpoint = [track.streamProtocol isEqualToString:@"progressive"] ? @"/api/stream.mp3" : @"/api/stream.m3u8";
        NSMutableString *urlStr = [NSMutableString stringWithFormat:@"%@%@?id=%@",
                                   [cfg normalizedProxyBaseURL],
                                   endpoint,
                                   [SCAPIClient urlEncode:track.trackId ?: @""]];
        if (track.permalinkURL.length > 0) {
            [urlStr appendFormat:@"&url=%@", [SCAPIClient urlEncode:track.permalinkURL]];
        }
        if (track.transcodingURL.length > 0) {
            [urlStr appendFormat:@"&tc=%@", [SCAPIClient urlEncode:track.transcodingURL]];
        }
        if (track.trackAuthorization.length > 0) {
            [urlStr appendFormat:@"&auth=%@", [SCAPIClient urlEncode:track.trackAuthorization]];
        }
        NSURL *streamURL = [NSURL URLWithString:urlStr];
        if (completion) completion(streamURL, nil);
        return;
    }

    // Direct Mode: resolve transcoding URL with fresh client_id.
    // If track came from Favorites (old transcoding/auth), fallback to refreshing track metadata!
    [self directResolveStreamForTrack:track refreshedMetadata:NO completion:completion];
}

- (void)directResolveStreamForTrack:(SCTrack *)track
                  refreshedMetadata:(BOOL)refreshedMetadata
                         completion:(SCStreamURLCompletion)completion {
    [self ensureClientIDWithCompletion:^(NSString *clientID, NSError *error) {
        if (error || clientID.length == 0) {
            if (completion) completion(nil, error);
            return;
        }

        if (track.transcodingURL.length == 0) {
            if (!refreshedMetadata) {
                [self refreshTrackMetadataAndResolveStream:track clientID:clientID completion:completion];
            } else {
                if (completion) completion(nil, [self errorWithCode:-30 message:@"Bài hát này không có luồng âm thanh tương thích iOS 6 (MP3/HLS)."]);
            }
            return;
        }

        NSMutableString *tcReq = [NSMutableString stringWithString:track.transcodingURL];
        NSString *sep = ([tcReq rangeOfString:@"?"].location == NSNotFound) ? @"?" : @"&";
        [tcReq appendFormat:@"%@client_id=%@", sep, [SCAPIClient urlEncode:clientID]];
        if (track.trackAuthorization.length > 0) {
            [tcReq appendFormat:@"&track_authorization=%@", [SCAPIClient urlEncode:track.trackAuthorization]];
        }

        [SCURLFetcher fetchURL:[NSURL URLWithString:tcReq] headers:nil timeout:20.0 completion:^(NSData *data, NSInteger statusCode, NSError *fetchErr) {
            if ((statusCode == 401 || statusCode == 403 || statusCode == 404) && !refreshedMetadata) {
                if ((statusCode == 401 || statusCode == 403) && [SCConfig sharedConfig].customClientID.length == 0) {
                    [SCConfig sharedConfig].cachedClientID = @"";
                }
                [self ensureClientIDWithCompletion:^(NSString *newCID, NSError *cidErr) {
                    if (cidErr || newCID.length == 0) {
                        if (completion) completion(nil, cidErr);
                        return;
                    }
                    [self refreshTrackMetadataAndResolveStream:track clientID:newCID completion:completion];
                }];
                return;
            }

            if (fetchErr || statusCode >= 400 || data.length == 0) {
                if (completion) completion(nil, [self errorWithCode:statusCode ?: -1 message:[self friendlyMessageForError:fetchErr statusCode:statusCode]]);
                return;
            }

            NSError *jsonErr = nil;
            NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
            NSString *finalURLString = [dict isKindOfClass:[NSDictionary class]] ? dict[@"url"] : nil;
            if ([finalURLString isKindOfClass:[NSString class]] && finalURLString.length > 0) {
                if (completion) completion([NSURL URLWithString:finalURLString], nil);
            } else {
                if (completion) completion(nil, [self errorWithCode:-31 message:@"Không nhận được URL phát nhạc từ SoundCloud."]);
            }
        }];
    }];
}

- (void)refreshTrackMetadataAndResolveStream:(SCTrack *)track
                                    clientID:(NSString *)clientID
                                  completion:(SCStreamURLCompletion)completion {
    NSString *metaURL = nil;
    if (track.trackId.length > 0 && ![track.trackId hasPrefix:@"url_"]) {
        metaURL = [NSString stringWithFormat:@"%@/tracks/%@?client_id=%@",
                   kSoundCloudAPIBase,
                   [SCAPIClient urlEncode:track.trackId],
                   [SCAPIClient urlEncode:clientID]];
    } else if (track.permalinkURL.length > 0) {
        metaURL = [NSString stringWithFormat:@"%@/resolve?url=%@&client_id=%@",
                   kSoundCloudAPIBase,
                   [SCAPIClient urlEncode:track.permalinkURL],
                   [SCAPIClient urlEncode:clientID]];
    }

    if (metaURL.length == 0) {
        if (completion) completion(nil, [self errorWithCode:-32 message:@"Không thể làm mới thông tin bài hát."]);
        return;
    }

    [SCURLFetcher fetchURL:[NSURL URLWithString:metaURL] headers:nil timeout:20.0 completion:^(NSData *data, NSInteger statusCode, NSError *fetchErr) {
        if (fetchErr || statusCode >= 400 || data.length == 0) {
            if (completion) completion(nil, [self errorWithCode:statusCode ?: -1 message:[self friendlyMessageForError:fetchErr statusCode:statusCode]]);
            return;
        }
        NSError *parseErr = nil;
        NSArray *tracks = [self parseTracksFromJSONData:data error:&parseErr];
        SCTrack *fresh = (tracks.count > 0) ? tracks[0] : nil;
        if (!fresh || fresh.transcodingURL.length == 0) {
            if (completion) completion(nil, [self errorWithCode:-33 message:@"Không tìm thấy luồng phát mới cho bài hát này."]);
            return;
        }
        track.transcodingURL = fresh.transcodingURL;
        track.streamProtocol = fresh.streamProtocol;
        track.trackAuthorization = fresh.trackAuthorization;
        if (fresh.artworkURL.length > 0) {
            track.artworkURL = fresh.artworkURL;
            track.smallArtworkURL = fresh.smallArtworkURL;
        }
        [self directResolveStreamForTrack:track refreshedMetadata:YES completion:completion];
    }];
}

#pragma mark - Connection Test

- (void)testConnectionWithCompletion:(SCConnectionTestCompletion)completion {
    SCConfig *cfg = [SCConfig sharedConfig];
    if (cfg.isProxyConfiguredAndEnabled) {
        NSString *healthURL = [NSString stringWithFormat:@"%@/api/health", [cfg normalizedProxyBaseURL]];
        [SCURLFetcher fetchURL:[NSURL URLWithString:healthURL] headers:nil timeout:10.0 completion:^(NSData *data, NSInteger statusCode, NSError *error) {
            if (error || statusCode >= 400) {
                if (completion) completion(NO, [self friendlyMessageForError:error statusCode:statusCode]);
                return;
            }
            NSString *msg = @"Kết nối máy chủ Proxy thành công!";
            if (data.length > 0) {
                NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([dict isKindOfClass:[NSDictionary class]] && dict[@"client_id_ok"]) {
                    BOOL ok = [dict[@"client_id_ok"] boolValue];
                    msg = ok ? @"Proxy hoạt động tốt & đã sẵn sàng SoundCloud client_id!" : @"Proxy kết nối được nhưng chưa lấy được SoundCloud client_id.";
                }
            }
            if (completion) completion(YES, msg);
        }];
    } else {
        [SCConfig sharedConfig].cachedClientID = @"";
        [self refreshClientIDWithCompletion:^(NSString *clientID, NSError *error) {
            if (error || clientID.length == 0) {
                if (completion) completion(NO, error.localizedDescription ?: @"Không lấy được client_id trực tiếp.");
            } else {
                NSString *preview = clientID.length > 8 ? [clientID substringToIndex:8] : clientID;
                if (completion) completion(YES, [NSString stringWithFormat:@"Kết nối trực tiếp thành công! (client_id: %@...)", preview]);
            }
        }];
    }
}

@end
