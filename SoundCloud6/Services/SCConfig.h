//
//  SCConfig.h
//  SoundCloud6
//
//  Stores app configuration in NSUserDefaults (Proxy Relay vs Direct API v2)
//

#import <Foundation/Foundation.h>

extern NSString *const SCConfigDidChangeNotification;

@interface SCConfig : NSObject

+ (instancetype)sharedConfig;

// YES = use local/LAN Python relay server (recommended for iOS 6.1.3 TLS compatibility)
// NO  = connect directly to api-v2.soundcloud.com via HTTPS
@property (nonatomic, assign) BOOL useProxyMode;

// Example: @"http://192.168.1.100:8086"
@property (nonatomic, copy) NSString *proxyBaseURL;

// Optional manual SoundCloud client_id override for Direct Mode
@property (nonatomic, copy) NSString *customClientID;

// Auto-scraped client_id cached between launches
@property (nonatomic, copy) NSString *cachedClientID;

// Allow relaxed TLS certificate validation on legacy iOS 6.1.3 (useful when root CAs are outdated)
@property (nonatomic, assign) BOOL allowInsecureHTTPS;

- (NSString *)normalizedProxyBaseURL;
- (BOOL)isProxyConfiguredAndEnabled;
- (NSString *)effectiveClientID;

@end
