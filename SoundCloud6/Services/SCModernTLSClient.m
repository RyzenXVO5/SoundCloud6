//
//  SCModernTLSClient.m
//  SoundCloud6
//

#import "SCModernTLSClient.h"

#include <errno.h>
#include <netdb.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/types.h>
#include <unistd.h>

#include "mbedtls/ctr_drbg.h"
#include "mbedtls/entropy.h"
#include "mbedtls/error.h"
#include "mbedtls/ssl.h"

// Provide iOS 6.1.3-safe hardware entropy using arc4random() (libSystem.B.dylib, iOS 2.0+)
// so mbedTLS never references iOS 10+ getentropy() or SecRandomCopyBytes().
int mbedtls_hardware_poll(void *data, unsigned char *output, size_t len, size_t *olen) {
    (void)data;
    size_t i = 0;
    while (i < len) {
        uint32_t r = arc4random();
        size_t chunk = (len - i < sizeof(r)) ? (len - i) : sizeof(r);
        memcpy(output + i, &r, chunk);
        i += chunk;
    }
    if (olen) {
        *olen = len;
    }
    return 0;
}

static int sc_bio_send(void *ctx, const unsigned char *buf, size_t len) {
    int fd = *(int *)ctx;
    ssize_t ret;
    do {
        ret = send(fd, buf, len, 0);
    } while (ret < 0 && errno == EINTR);
    if (ret < 0) {
        if (errno == EAGAIN || errno == EWOULDBLOCK) {
            return MBEDTLS_ERR_SSL_WANT_WRITE;
        }
        return -0x004E; // MBEDTLS_ERR_NET_SEND_FAILED
    }
    return (int)ret;
}

static int sc_bio_recv(void *ctx, unsigned char *buf, size_t len) {
    int fd = *(int *)ctx;
    ssize_t ret;
    do {
        ret = recv(fd, buf, len, 0);
    } while (ret < 0 && errno == EINTR);
    if (ret < 0) {
        if (errno == EAGAIN || errno == EWOULDBLOCK) {
            return MBEDTLS_ERR_SSL_WANT_READ;
        }
        return -0x004C; // MBEDTLS_ERR_NET_RECV_FAILED
    }
    return (int)ret;
}

static int sc_connect_tcp(const char *host, const char *port, int timeoutSec) {
    struct addrinfo hints;
    struct addrinfo *res = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;

    if (getaddrinfo(host, port, &hints, &res) != 0 || !res) {
        return -1;
    }

    int sock = -1;
    for (struct addrinfo *p = res; p != NULL; p = p->ai_next) {
        int fd = socket(p->ai_family, p->ai_socktype, p->ai_protocol);
        if (fd < 0) continue;

        int noSigPipe = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, sizeof(noSigPipe));

        struct timeval tv;
        tv.tv_sec = (timeoutSec > 0) ? timeoutSec : 20;
        tv.tv_usec = 0;
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        if (connect(fd, p->ai_addr, p->ai_addrlen) == 0) {
            sock = fd;
            break;
        }
        close(fd);
    }

    freeaddrinfo(res);
    return sock;
}

static NSData *sc_decode_chunked_body(NSData *rawBody) {
    const uint8_t *b = (const uint8_t *)rawBody.bytes;
    size_t len = rawBody.length;
    size_t pos = 0;
    NSMutableData *decoded = [NSMutableData dataWithCapacity:len];

    while (pos < len) {
        // Find CRLF terminating chunk size line
        size_t lineEnd = pos;
        while (lineEnd + 1 < len && !(b[lineEnd] == '\r' && b[lineEnd + 1] == '\n')) {
            lineEnd++;
        }
        if (lineEnd + 1 >= len) break;

        char sizeBuf[32];
        size_t lineLen = lineEnd - pos;
        if (lineLen >= sizeof(sizeBuf)) lineLen = sizeof(sizeBuf) - 1;
        memcpy(sizeBuf, b + pos, lineLen);
        sizeBuf[lineLen] = '\0';

        // Strip optional chunk extensions (;...)
        char *semi = strchr(sizeBuf, ';');
        if (semi) *semi = '\0';

        unsigned long chunkSize = strtoul(sizeBuf, NULL, 16);
        pos = lineEnd + 2; // skip \r\n

        if (chunkSize == 0) {
            break;
        }
        if (pos + chunkSize > len) {
            // Partial trailing chunk — append what we have
            [decoded appendBytes:(b + pos) length:(len - pos)];
            break;
        }
        [decoded appendBytes:(b + pos) length:chunkSize];
        pos += chunkSize;
        if (pos + 1 < len && b[pos] == '\r' && b[pos + 1] == '\n') {
            pos += 2;
        }
    }
    return decoded;
}

@implementation SCModernTLSClient

+ (NSData *)syncFetchURL:(NSURL *)url
                 headers:(NSDictionary *)headers
                 timeout:(NSTimeInterval)timeout
      stopAtNonShortlink:(BOOL)stopAtNonShortlink
              statusCode:(NSInteger *)outStatusCode
                finalURL:(NSURL **)outFinalURL
                   error:(NSError **)outError {
    if (!url || !url.host.length) {
        if (outError) {
            *outError = [NSError errorWithDomain:@"SCModernTLSClient"
                                            code:-1
                                        userInfo:@{NSLocalizedDescriptionKey: @"URL không hợp lệ."}];
        }
        return nil;
    }

    NSURL *currentURL = url;
    int maxRedirects = 6;
    int timeoutSec = (timeout > 0) ? (int)timeout : 20;

    for (int hop = 0; hop <= maxRedirects; hop++) {
        NSString *scheme = [currentURL.scheme lowercaseString] ?: @"https";
        BOOL useTLS = [scheme isEqualToString:@"https"];
        NSString *host = currentURL.host;
        NSNumber *portNum = currentURL.port;
        NSString *portStr = portNum ? [portNum stringValue] : (useTLS ? @"443" : @"80");

        // Reconstruct exact request path + query (preserve original percent-encoding!)
        NSString *absStr = currentURL.absoluteString;
        NSString *pathAndQuery = @"/";
        NSRange schemeRange = [absStr rangeOfString:@"://"];
        if (schemeRange.location != NSNotFound) {
            NSUInteger afterScheme = NSMaxRange(schemeRange);
            NSRange slashRange = [absStr rangeOfString:@"/" options:0 range:NSMakeRange(afterScheme, absStr.length - afterScheme)];
            if (slashRange.location != NSNotFound) {
                pathAndQuery = [absStr substringFromIndex:slashRange.location];
                NSRange frag = [pathAndQuery rangeOfString:@"#"];
                if (frag.location != NSNotFound) {
                    pathAndQuery = [pathAndQuery substringToIndex:frag.location];
                }
            }
        }

        int sock = sc_connect_tcp([host UTF8String], [portStr UTF8String], timeoutSec);
        if (sock < 0) {
            if (outError) {
                *outError = [NSError errorWithDomain:NSURLErrorDomain
                                                code:NSURLErrorCannotConnectToHost
                                            userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Không thể kết nối tới %@.", host]}];
            }
            return nil;
        }

        mbedtls_ssl_context ssl;
        mbedtls_ssl_config conf;
        mbedtls_entropy_context entropy;
        mbedtls_ctr_drbg_context ctr_drbg;
        BOOL tlsInited = NO;

        if (useTLS) {
            mbedtls_ssl_init(&ssl);
            mbedtls_ssl_config_init(&conf);
            mbedtls_entropy_init(&entropy);
            mbedtls_ctr_drbg_init(&ctr_drbg);
            tlsInited = YES;

            const char *pers = "sc6_ios6_tls";
            int ret = mbedtls_ctr_drbg_seed(&ctr_drbg, mbedtls_entropy_func, &entropy,
                                            (const unsigned char *)pers, strlen(pers));
            if (ret == 0) {
                ret = mbedtls_ssl_config_defaults(&conf,
                                                  MBEDTLS_SSL_IS_CLIENT,
                                                  MBEDTLS_SSL_TRANSPORT_STREAM,
                                                  MBEDTLS_SSL_PRESET_DEFAULT);
            }
            if (ret == 0) {
                mbedtls_ssl_conf_authmode(&conf, MBEDTLS_SSL_VERIFY_NONE);
                mbedtls_ssl_conf_rng(&conf, mbedtls_ctr_drbg_random, &ctr_drbg);
                ret = mbedtls_ssl_setup(&ssl, &conf);
            }
            if (ret == 0) {
                ret = mbedtls_ssl_set_hostname(&ssl, [host UTF8String]);
            }
            if (ret == 0) {
                mbedtls_ssl_set_bio(&ssl, &sock, sc_bio_send, sc_bio_recv, NULL);
                while ((ret = mbedtls_ssl_handshake(&ssl)) != 0) {
                    if (ret != MBEDTLS_ERR_SSL_WANT_READ && ret != MBEDTLS_ERR_SSL_WANT_WRITE) {
                        break;
                    }
                }
            }

            if (ret != 0) {
                char errBuf[128];
                mbedtls_strerror(ret, errBuf, sizeof(errBuf));
                mbedtls_ssl_free(&ssl);
                mbedtls_ssl_config_free(&conf);
                mbedtls_ctr_drbg_free(&ctr_drbg);
                mbedtls_entropy_free(&entropy);
                close(sock);
                if (outError) {
                    NSString *msg = [NSString stringWithFormat:@"Lỗi bắt tay TLS (%@: -0x%04X %s)", host, -ret, errBuf];
                    *outError = [NSError errorWithDomain:@"SCModernTLSClient"
                                                    code:ret
                                                userInfo:@{NSLocalizedDescriptionKey: msg}];
                }
                return nil;
            }
        }

        // Build HTTP/1.1 request
        NSString *hostHeader = portNum ? [NSString stringWithFormat:@"%@:%@", host, portStr] : host;
        NSMutableString *req = [NSMutableString stringWithFormat:
                                @"GET %@ HTTP/1.1\r\n"
                                @"Host: %@\r\n"
                                @"Accept-Encoding: identity\r\n"
                                @"Connection: close\r\n",
                                pathAndQuery, hostHeader];

        BOOL hasUA = NO;
        BOOL hasAccept = NO;
        for (NSString *k in headers) {
            if ([[k lowercaseString] isEqualToString:@"user-agent"]) hasUA = YES;
            if ([[k lowercaseString] isEqualToString:@"accept"]) hasAccept = YES;
            [req appendFormat:@"%@: %@\r\n", k, headers[k]];
        }
        if (!hasUA) {
            [req appendString:@"User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36\r\n"];
        }
        if (!hasAccept) {
            [req appendString:@"Accept: */*\r\n"];
        }
        [req appendString:@"\r\n"];

        NSData *reqData = [req dataUsingEncoding:NSUTF8StringEncoding];
        const uint8_t *wptr = (const uint8_t *)reqData.bytes;
        size_t wrem = reqData.length;
        BOOL writeOK = YES;
        while (wrem > 0) {
            int wn = useTLS ? mbedtls_ssl_write(&ssl, wptr, wrem) : (int)send(sock, wptr, wrem, 0);
            if (wn > 0) {
                wptr += wn;
                wrem -= (size_t)wn;
            } else if (useTLS && (wn == MBEDTLS_ERR_SSL_WANT_READ || wn == MBEDTLS_ERR_SSL_WANT_WRITE)) {
                continue;
            } else if (!useTLS && wn < 0 && errno == EINTR) {
                continue;
            } else {
                writeOK = NO;
                break;
            }
        }

        NSMutableData *rawResponse = [NSMutableData data];
        NSInteger headerEndIdx = -1;
        NSInteger statusCode = 0;
        NSString *locationHeader = nil;
        BOOL isChunked = NO;
        long long contentLength = -1;

        if (writeOK) {
            uint8_t rbuf[16384];
            while (YES) {
                int rn = useTLS ? mbedtls_ssl_read(&ssl, rbuf, sizeof(rbuf)) : (int)recv(sock, rbuf, sizeof(rbuf), 0);
                if (rn > 0) {
                    [rawResponse appendBytes:rbuf length:(NSUInteger)rn];
                    if (headerEndIdx < 0) {
                        // Look for \r\n\r\n header delimiter
                        const uint8_t *rb = (const uint8_t *)rawResponse.bytes;
                        NSUInteger rlen = rawResponse.length;
                        for (NSUInteger i = 0; i + 3 < rlen; i++) {
                            if (rb[i] == '\r' && rb[i + 1] == '\n' && rb[i + 2] == '\r' && rb[i + 3] == '\n') {
                                headerEndIdx = (NSInteger)(i + 4);
                                NSString *hdrStr = [[NSString alloc] initWithBytes:rb length:i encoding:NSISOLatin1StringEncoding];
                                NSArray *hlines = [hdrStr componentsSeparatedByString:@"\r\n"];
                                if (hlines.count > 0) {
                                    NSArray *sp = [hlines[0] componentsSeparatedByString:@" "];
                                    if (sp.count >= 2) statusCode = [sp[1] integerValue];
                                }
                                for (NSUInteger li = 1; li < hlines.count; li++) {
                                    NSString *hl = hlines[li];
                                    NSRange colon = [hl rangeOfString:@":"];
                                    if (colon.location == NSNotFound) continue;
                                    NSString *hk = [[[hl substringToIndex:colon.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
                                    NSString *hv = [[hl substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                                    if ([hk isEqualToString:@"location"]) {
                                        locationHeader = hv;
                                    } else if ([hk isEqualToString:@"transfer-encoding"] && [[hv lowercaseString] rangeOfString:@"chunked"].location != NSNotFound) {
                                        isChunked = YES;
                                    } else if ([hk isEqualToString:@"content-length"]) {
                                        contentLength = [hv longLongValue];
                                    }
                                }
                                break;
                            }
                        }
                        // If redirect (3xx) or redirect-only mode, stop reading body immediately!
                        if (headerEndIdx >= 0 && (stopAtNonShortlink || (statusCode >= 300 && statusCode < 400 && locationHeader.length > 0))) {
                            break;
                        }
                    }
                    // If we know Content-Length and already received all bytes, stop early without waiting for TCP FIN
                    if (headerEndIdx >= 0 && contentLength >= 0 &&
                        (long long)(rawResponse.length - (NSUInteger)headerEndIdx) >= contentLength) {
                        break;
                    }
                } else if (rn == 0) {
                    break; // Clean EOF
                } else if (useTLS && (rn == MBEDTLS_ERR_SSL_WANT_READ || rn == MBEDTLS_ERR_SSL_WANT_WRITE)) {
                    continue;
                } else if (useTLS && rn == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY) {
                    break;
                } else if (!useTLS && errno == EINTR) {
                    continue;
                } else {
                    break;
                }
            }
        }

        if (tlsInited) {
            mbedtls_ssl_close_notify(&ssl);
            mbedtls_ssl_free(&ssl);
            mbedtls_ssl_config_free(&conf);
            mbedtls_ctr_drbg_free(&ctr_drbg);
            mbedtls_entropy_free(&entropy);
        }
        close(sock);

        if (!writeOK || headerEndIdx < 0) {
            if (outError) {
                *outError = [NSError errorWithDomain:NSURLErrorDomain
                                                code:NSURLErrorTimedOut
                                            userInfo:@{NSLocalizedDescriptionKey: @"Kết nối bị ngắt hoặc hết thời gian chờ."}];
            }
            return nil;
        }

        // Handle 3xx redirects
        if (statusCode >= 300 && statusCode < 400 && locationHeader.length > 0) {
            NSURL *nextURL = [NSURL URLWithString:locationHeader relativeToURL:currentURL];
            if (!nextURL) {
                NSString *encodedLoc = [locationHeader stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
                nextURL = [NSURL URLWithString:encodedLoc relativeToURL:currentURL];
            }
            if (nextURL) {
                currentURL = [nextURL absoluteURL];
                if (stopAtNonShortlink) {
                    NSString *nextHost = [currentURL.host lowercaseString];
                    if (nextHost.length > 0 &&
                        [nextHost rangeOfString:@"on.soundcloud.com"].location == NSNotFound &&
                        [nextHost rangeOfString:@"snd.sc"].location == NSNotFound) {
                        if (outStatusCode) *outStatusCode = statusCode;
                        if (outFinalURL) *outFinalURL = currentURL;
                        return [NSData data];
                    }
                }
                continue;
            }
        }

        if (outStatusCode) *outStatusCode = statusCode;
        if (outFinalURL) *outFinalURL = currentURL;

        if (stopAtNonShortlink) {
            return [NSData data];
        }

        NSData *body = [rawResponse subdataWithRange:NSMakeRange((NSUInteger)headerEndIdx, rawResponse.length - (NSUInteger)headerEndIdx)];
        if (isChunked) {
            body = sc_decode_chunked_body(body);
        } else if (contentLength >= 0 && (long long)body.length > contentLength) {
            body = [body subdataWithRange:NSMakeRange(0, (NSUInteger)contentLength)];
        }
        return body;
    }

    if (outError) {
        *outError = [NSError errorWithDomain:NSURLErrorDomain
                                        code:NSURLErrorHTTPTooManyRedirects
                                    userInfo:@{NSLocalizedDescriptionKey: @"Quá nhiều chuyển hướng HTTP."}];
    }
    return nil;
}

@end
