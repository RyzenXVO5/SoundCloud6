//
//  SCModernTLSClient.h
//  SoundCloud6
//
//  Embedded modern TLS 1.2 (AES-GCM / ChaCha20-Poly1305 / ECDHE / SNI) HTTP/1.1
//  client powered by statically linked mbedTLS 2.28 LTS for iOS 6.1.3 (armv7).
//  Allows iPhone 4s to connect directly to modern HTTPS servers (SoundCloud /
//  CloudFront / Cloudflare) without any computer or external proxy!
//

#import <Foundation/Foundation.h>

@interface SCModernTLSClient : NSObject

// Synchronous HTTPS/HTTP GET request (call from a background queue).
// Follows HTTP redirects (up to 6 hops). If stopAtNonShortlink is YES, stops as
// soon as a redirect lands outside on.soundcloud.com / snd.sc and returns that URL.
+ (NSData *)syncFetchURL:(NSURL *)url
                 headers:(NSDictionary *)headers
                 timeout:(NSTimeInterval)timeout
      stopAtNonShortlink:(BOOL)stopAtNonShortlink
              statusCode:(NSInteger *)outStatusCode
                finalURL:(NSURL **)outFinalURL
                   error:(NSError **)outError;

@end
