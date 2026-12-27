//
//  SCLocalHLSProxy.m
//  SoundCloud6
//

#import "SCLocalHLSProxy.h"
#import "SCModernTLSClient.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <string.h>

static uint32_t SCReadBE32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static const uint8_t *SCFindFourCC(const uint8_t *buf, size_t len, const char *fourcc) {
    if (!buf || len < 8) return NULL;
    for (size_t i = 4; i + 4 <= len; i++) {
        if (buf[i] == (uint8_t)fourcc[0] &&
            buf[i + 1] == (uint8_t)fourcc[1] &&
            buf[i + 2] == (uint8_t)fourcc[2] &&
            buf[i + 3] == (uint8_t)fourcc[3]) {
            return buf + i;
        }
    }
    return NULL;
}

static void SCParseAudioSpecificConfig(NSData *initData, uint8_t *outAOT, uint8_t *outFreqIdx, uint8_t *outChanCfg) {
    // Sensible defaults for SoundCloud AAC-LC 44.1kHz stereo
    *outAOT = 2;
    *outFreqIdx = 4;
    *outChanCfg = 2;

    const uint8_t *b = (const uint8_t *)initData.bytes;
    size_t len = initData.length;
    const uint8_t *esds = SCFindFourCC(b, len, "esds");
    if (!esds) return;

    size_t esdsOffset = (size_t)(esds - b);
    uint32_t boxSize = SCReadBE32(b + esdsOffset - 4);
    size_t p = esdsOffset + 8; // skip 'esds' + version/flags
    size_t end = esdsOffset - 4 + boxSize;
    if (end > len) end = len;

    while (p + 2 < end) {
        uint8_t tag = b[p++];
        uint32_t dlen = 0;
        for (int k = 0; k < 4 && p < end; k++) {
            uint8_t x = b[p++];
            dlen = (dlen << 7) | (x & 0x7F);
            if ((x & 0x80) == 0) break;
        }
        if (tag == 0x03) {
            if (p + 3 > end) break;
            p += 3; // ES_ID(2) + flags(1)
        } else if (tag == 0x04) {
            if (p + 13 > end) break;
            p += 13; // DecoderConfigDescriptor header
        } else if (tag == 0x05) {
            if (p + 2 <= end) {
                uint8_t asc0 = b[p];
                uint8_t asc1 = b[p + 1];
                uint8_t aot = (asc0 >> 3) & 0x1F;
                uint8_t freq = ((asc0 & 0x07) << 1) | ((asc1 >> 7) & 0x01);
                uint8_t chan = (asc1 >> 3) & 0x0F;
                if (aot >= 1 && aot <= 4 && freq <= 12 && chan >= 1 && chan <= 7) {
                    *outAOT = aot;
                    *outFreqIdx = freq;
                    *outChanCfg = chan;
                }
            }
            break;
        } else {
            p += dlen;
        }
    }
}

static NSData *SCConvertFMP4SegmentToADTS(NSData *segData, uint8_t aot, uint8_t freqIdx, uint8_t chanCfg) {
    const uint8_t *b = (const uint8_t *)segData.bytes;
    size_t len = segData.length;
    if (!b || len < 32) return nil;

    const uint8_t *trun = SCFindFourCC(b, len, "trun");
    const uint8_t *mdat = SCFindFourCC(b, len, "mdat");
    if (!trun || !mdat) return nil;

    size_t trunPos = (size_t)(trun - b);
    size_t mdatPos = (size_t)(mdat - b);
    if (trunPos + 12 > len || mdatPos < 4 || mdatPos + 4 > len) return nil;

    uint32_t trunFlags = ((uint32_t)b[trunPos + 5] << 16) | ((uint32_t)b[trunPos + 6] << 8) | (uint32_t)b[trunPos + 7];
    uint32_t sampleCount = SCReadBE32(b + trunPos + 8);
    uint32_t mdatBoxSize = SCReadBE32(b + mdatPos - 4);
    size_t mdatDataStart = mdatPos + 4;
    size_t mdatDataLen = (mdatBoxSize >= 8 && mdatPos - 4 + mdatBoxSize <= len) ? (mdatBoxSize - 8) : (len - mdatDataStart);

    // Optional default sample size from tfhd
    uint32_t defaultSampleSize = 0;
    const uint8_t *tfhd = SCFindFourCC(b, len, "tfhd");
    if (tfhd) {
        size_t tfhdPos = (size_t)(tfhd - b);
        if (tfhdPos + 12 <= len) {
            uint32_t tfhdFlags = ((uint32_t)b[tfhdPos + 5] << 16) | ((uint32_t)b[tfhdPos + 6] << 8) | (uint32_t)b[tfhdPos + 7];
            size_t fp = tfhdPos + 12;
            if (tfhdFlags & 0x000001) fp += 8; // base_data_offset
            if (tfhdFlags & 0x000002) fp += 4; // sample_description_index
            if (tfhdFlags & 0x000008) fp += 4; // default_sample_duration
            if ((tfhdFlags & 0x000010) && fp + 4 <= len) {
                defaultSampleSize = SCReadBE32(b + fp);
            }
        }
    }

    size_t tp = trunPos + 12;
    if (trunFlags & 0x000001) tp += 4; // data_offset
    if (trunFlags & 0x000004) tp += 4; // first_sample_flags

    NSMutableData *out = [NSMutableData dataWithCapacity:mdatDataLen + sampleCount * 7];
    size_t mp = mdatDataStart;
    size_t mdatEnd = mdatDataStart + mdatDataLen;
    uint8_t profile = (aot > 0) ? (aot - 1) : 1; // ADTS profile = AOT - 1 (AAC-LC = 1)

    for (uint32_t i = 0; i < sampleCount; i++) {
        uint32_t sampleSize = defaultSampleSize;
        if (trunFlags & 0x000100) tp += 4; // sample_duration
        if (trunFlags & 0x000200) {
            if (tp + 4 > len) break;
            sampleSize = SCReadBE32(b + tp);
            tp += 4;
        }
        if (trunFlags & 0x000400) tp += 4; // sample_flags
        if (trunFlags & 0x000800) tp += 4; // sample_composition_time_offset

        if (sampleSize == 0 || mp + sampleSize > mdatEnd) break;

        uint32_t frameLen = sampleSize + 7;
        uint8_t adts[7];
        adts[0] = 0xFF;
        adts[1] = 0xF1; // MPEG-4, Layer 0, no CRC
        adts[2] = (uint8_t)(((profile & 0x03) << 6) | ((freqIdx & 0x0F) << 2) | ((chanCfg >> 2) & 0x01));
        adts[3] = (uint8_t)(((chanCfg & 0x03) << 6) | ((frameLen >> 11) & 0x03));
        adts[4] = (uint8_t)((frameLen >> 3) & 0xFF);
        adts[5] = (uint8_t)(((frameLen & 0x07) << 5) | 0x1F);
        adts[6] = 0xFC;

        [out appendBytes:adts length:7];
        [out appendBytes:(b + mp) length:sampleSize];
        mp += sampleSize;
    }

    return out.length > 0 ? out : nil;
}

@interface SCHLSStreamSession : NSObject
@property (nonatomic, copy) NSString *remoteM3U8URL;
@property (nonatomic, strong) NSMutableArray *segmentURLs;
@property (nonatomic, assign) uint8_t aot;
@property (nonatomic, assign) uint8_t freqIdx;
@property (nonatomic, assign) uint8_t chanCfg;
@property (nonatomic, assign) BOOL isFMP4;
@end

@implementation SCHLSStreamSession
@end

@interface SCLocalHLSProxy () {
    dispatch_queue_t _acceptQueue;
    dispatch_queue_t _workerQueue;
}
@property (nonatomic, assign) int listenFD;
@property (nonatomic, assign) uint16_t port;
@property (nonatomic, strong) NSMutableDictionary *sessions;
@property (nonatomic, assign) NSUInteger nextToken;
@end

@implementation SCLocalHLSProxy

+ (instancetype)sharedProxy {
    static SCLocalHLSProxy *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[SCLocalHLSProxy alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        _listenFD = -1;
        _sessions = [NSMutableDictionary dictionary];
        _acceptQueue = dispatch_queue_create("com.classic.soundcloud6.hls.accept", DISPATCH_QUEUE_SERIAL);
        _workerQueue = dispatch_queue_create("com.classic.soundcloud6.hls.worker", DISPATCH_QUEUE_CONCURRENT);
    }
    return self;
}

- (BOOL)ensureStarted {
    @synchronized (self) {
        if (self.listenFD >= 0 && self.port > 0) {
            return YES;
        }
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) return NO;

        int yes = 1;
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

        struct sockaddr_in addr;
        memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        addr.sin_port = htons(0); // ephemeral port

        if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 16) != 0) {
            close(fd);
            return NO;
        }

        socklen_t alen = sizeof(addr);
        if (getsockname(fd, (struct sockaddr *)&addr, &alen) != 0) {
            close(fd);
            return NO;
        }

        self.listenFD = fd;
        self.port = ntohs(addr.sin_port);

        dispatch_async(_acceptQueue, ^{
            while (self.listenFD >= 0) {
                struct sockaddr_in cli;
                socklen_t clen = sizeof(cli);
                int cfd = accept(self.listenFD, (struct sockaddr *)&cli, &clen);
                if (cfd < 0) continue;
                int noSigPipe = 1;
                setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, sizeof(noSigPipe));
                dispatch_async(_workerQueue, ^{
                    @autoreleasepool {
                        [self handleClientFD:cfd];
                    }
                    close(cfd);
                });
            }
        });

        return YES;
    }
}

- (NSURL *)localURLForRemoteHLSURL:(NSURL *)remoteURL {
    if (!remoteURL) return nil;
    if (![self ensureStarted]) return remoteURL;

    NSString *token = nil;
    @synchronized (self) {
        self.nextToken++;
        token = [NSString stringWithFormat:@"s%lu", (unsigned long)self.nextToken];
        // Keep only the latest few sessions in memory
        if (self.sessions.count > 6) {
            [self.sessions removeAllObjects];
        }
        SCHLSStreamSession *sess = [[SCHLSStreamSession alloc] init];
        sess.remoteM3U8URL = remoteURL.absoluteString;
        sess.segmentURLs = [NSMutableArray array];
        sess.aot = 2;
        sess.freqIdx = 4;
        sess.chanCfg = 2;
        self.sessions[token] = sess;
    }

    NSString *localStr = [NSString stringWithFormat:@"http://127.0.0.1:%u/playlist/%@.m3u8", self.port, token];
    return [NSURL URLWithString:localStr];
}

- (NSData *)syncFetchURL:(NSURL *)url {
    if (!url) return nil;
    NSInteger code = 0;
    NSError *err = nil;
    NSData *data = [SCModernTLSClient syncFetchURL:url
                                           headers:nil
                                           timeout:20.0
                                stopAtNonShortlink:NO
                                        statusCode:&code
                                          finalURL:nil
                                             error:&err];
    if (err || code >= 400 || data.length == 0) {
        return nil;
    }
    return data;
}

- (void)sendHTTPResponse:(int)fd status:(NSString *)status contentType:(NSString *)ct body:(NSData *)body headOnly:(BOOL)headOnly {
    NSUInteger len = body ? body.length : 0;
    NSString *header = [NSString stringWithFormat:
                        @"HTTP/1.1 %@\r\n"
                        @"Content-Type: %@\r\n"
                        @"Content-Length: %lu\r\n"
                        @"Connection: close\r\n\r\n",
                        status, ct, (unsigned long)len];
    NSData *hData = [header dataUsingEncoding:NSUTF8StringEncoding];
    send(fd, hData.bytes, hData.length, 0);
    if (!headOnly && body && body.length > 0) {
        const uint8_t *ptr = (const uint8_t *)body.bytes;
        size_t remaining = body.length;
        while (remaining > 0) {
            ssize_t sent = send(fd, ptr, remaining, 0);
            if (sent <= 0) break;
            ptr += sent;
            remaining -= (size_t)sent;
        }
    }
}

- (void)handleClientFD:(int)fd {
    char buf[4096];
    ssize_t n = recv(fd, buf, sizeof(buf) - 1, 0);
    if (n <= 0) return;
    buf[n] = '\0';

    NSString *req = [NSString stringWithUTF8String:buf];
    NSArray *lines = [req componentsSeparatedByString:@"\r\n"];
    if (lines.count == 0) return;
    NSArray *parts = [lines[0] componentsSeparatedByString:@" "];
    if (parts.count < 2) return;

    BOOL headOnly = [[parts[0] uppercaseString] isEqualToString:@"HEAD"];
    NSString *path = parts[1];

    if ([path hasPrefix:@"/playlist/"] && [path hasSuffix:@".m3u8"]) {
        NSString *token = [[path substringFromIndex:10] stringByReplacingOccurrencesOfString:@".m3u8" withString:@""];
        SCHLSStreamSession *sess = nil;
        @synchronized (self) {
            sess = self.sessions[token];
        }
        if (!sess) {
            [self sendHTTPResponse:fd status:@"404 Not Found" contentType:@"text/plain" body:nil headOnly:headOnly];
            return;
        }

        NSData *rawM3U8 = [self syncFetchURL:[NSURL URLWithString:sess.remoteM3U8URL]];
        if (!rawM3U8) {
            [self sendHTTPResponse:fd status:@"502 Bad Gateway" contentType:@"text/plain" body:nil headOnly:headOnly];
            return;
        }

        NSString *m3u8Text = [[NSString alloc] initWithData:rawM3U8 encoding:NSUTF8StringEncoding];
        NSURL *baseURL = [NSURL URLWithString:sess.remoteM3U8URL];

        // Check for #EXT-X-MAP (fMP4 HLS v7)
        NSString *initURLStr = nil;
        NSRegularExpression *mapRegex = [NSRegularExpression regularExpressionWithPattern:@"#EXT-X-MAP:URI=\"([^\"]+)\""
                                                                                  options:0
                                                                                    error:nil];
        NSTextCheckingResult *mapMatch = [mapRegex firstMatchInString:m3u8Text options:0 range:NSMakeRange(0, m3u8Text.length)];
        if (mapMatch && mapMatch.numberOfRanges > 1) {
            NSString *rawInit = [m3u8Text substringWithRange:[mapMatch rangeAtIndex:1]];
            initURLStr = [[NSURL URLWithString:rawInit relativeToURL:baseURL] absoluteString];
        }

        if (initURLStr.length > 0) {
            sess.isFMP4 = YES;
            NSData *initData = [self syncFetchURL:[NSURL URLWithString:initURLStr]];
            if (initData.length > 0) {
                uint8_t aot = 2, freq = 4, ch = 2;
                SCParseAudioSpecificConfig(initData, &aot, &freq, &ch);
                sess.aot = aot;
                sess.freqIdx = freq;
                sess.chanCfg = ch;
            }
        }

        NSMutableArray *newSegs = [NSMutableArray array];
        NSMutableArray *outLines = [NSMutableArray array];
        NSArray *rawLines = [m3u8Text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
        for (NSString *line in rawLines) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length == 0) continue;
            if ([trimmed hasPrefix:@"#EXT-X-MAP:"]) {
                continue; // Strip fMP4 init map for iOS 6 HLS v3
            }
            if ([trimmed hasPrefix:@"#EXT-X-VERSION:"]) {
                [outLines addObject:@"#EXT-X-VERSION:3"];
                continue;
            }
            if ([trimmed hasPrefix:@"#"]) {
                [outLines addObject:trimmed];
            } else {
                NSString *absSeg = [[NSURL URLWithString:trimmed relativeToURL:baseURL] absoluteString];
                if (sess.isFMP4) {
                    NSUInteger idx = newSegs.count;
                    [newSegs addObject:absSeg];
                    NSString *localSeg = [NSString stringWithFormat:@"http://127.0.0.1:%u/seg/%@/%lu.aac",
                                          self.port, token, (unsigned long)idx];
                    [outLines addObject:localSeg];
                } else {
                    [outLines addObject:absSeg];
                }
            }
        }

        @synchronized (self) {
            sess.segmentURLs = newSegs;
        }

        NSString *rewritten = [[outLines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
        NSData *body = [rewritten dataUsingEncoding:NSUTF8StringEncoding];
        [self sendHTTPResponse:fd status:@"200 OK" contentType:@"application/vnd.apple.mpegurl" body:body headOnly:headOnly];
        return;
    }

    if ([path hasPrefix:@"/seg/"] && [path hasSuffix:@".aac"]) {
        NSString *rest = [[path substringFromIndex:5] stringByReplacingOccurrencesOfString:@".aac" withString:@""];
        NSArray *comps = [rest componentsSeparatedByString:@"/"];
        if (comps.count == 2) {
            NSString *token = comps[0];
            NSInteger idx = [comps[1] integerValue];
            SCHLSStreamSession *sess = nil;
            NSString *segURL = nil;
            uint8_t aot = 2, freq = 4, ch = 2;
            @synchronized (self) {
                sess = self.sessions[token];
                if (sess && idx >= 0 && idx < (NSInteger)sess.segmentURLs.count) {
                    segURL = sess.segmentURLs[(NSUInteger)idx];
                    aot = sess.aot;
                    freq = sess.freqIdx;
                    ch = sess.chanCfg;
                }
            }
            if (segURL.length > 0) {
                NSData *m4s = [self syncFetchURL:[NSURL URLWithString:segURL]];
                NSData *adts = m4s ? SCConvertFMP4SegmentToADTS(m4s, aot, freq, ch) : nil;
                if (adts.length > 0) {
                    [self sendHTTPResponse:fd status:@"200 OK" contentType:@"audio/aac" body:adts headOnly:headOnly];
                    return;
                }
            }
        }
        [self sendHTTPResponse:fd status:@"404 Not Found" contentType:@"text/plain" body:nil headOnly:headOnly];
        return;
    }

    [self sendHTTPResponse:fd status:@"404 Not Found" contentType:@"text/plain" body:nil headOnly:headOnly];
}

@end
