//
//  SCLocalHLSProxy.h
//  SoundCloud6
//
//  On-device loopback HTTP proxy (127.0.0.1) that transmuxes modern SoundCloud
//  fMP4 HLS v7 playlists (init.mp4 + dataNNN.m4s AAC-LC) into iOS 6.1.3-native
//  HLS v3 playlists with ADTS (.aac) segments — zero re-encoding.
//

#import <Foundation/Foundation.h>

@interface SCLocalHLSProxy : NSObject

+ (instancetype)sharedProxy;

// Starts loopback server if needed and returns an iOS 6 AVPlayer-compatible
// local http://127.0.0.1:<port>/stream/<token>.m3u8 URL for a remote HLS URL.
- (NSURL *)localURLForRemoteHLSURL:(NSURL *)remoteURL;

@end
