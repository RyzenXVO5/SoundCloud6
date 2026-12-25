//
//  SCConfig.m
//  SoundCloud6
//

#import "SCConfig.h"

NSString *const SCConfigDidChangeNotification = @"SCConfigDidChangeNotification";

static NSString *const kKeyUseProxyMode       = @"SC6_UseProxyMode";
static NSString *const kKeyProxyBaseURL       = @"SC6_ProxyBaseURL";
static NSString *const kKeyCustomClientID     = @"SC6_CustomClientID";
static NSString *const kKeyCachedClientID     = @"SC6_CachedClientID";
static NSString *const kKeyAllowInsecureHTTPS = @"SC6_AllowInsecureHTTPS";

@implementation SCConfig

+ (instancetype)sharedConfig {
    static SCConfig *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[SCConfig alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        [defaults registerDefaults:@{
            kKeyUseProxyMode: @NO,
            kKeyProxyBaseURL: @"http://192.168.1.100:8086",
            kKeyCustomClientID: @"",
            kKeyCachedClientID: @"",
            kKeyAllowInsecureHTTPS: @YES
        }];
    }
    return self;
}

- (BOOL)useProxyMode {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kKeyUseProxyMode];
}

- (void)setUseProxyMode:(BOOL)useProxyMode {
    [[NSUserDefaults standardUserDefaults] setBool:useProxyMode forKey:kKeyUseProxyMode];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCConfigDidChangeNotification object:self];
}

- (NSString *)proxyBaseURL {
    return [[NSUserDefaults standardUserDefaults] stringForKey:kKeyProxyBaseURL] ?: @"";
}

- (void)setProxyBaseURL:(NSString *)proxyBaseURL {
    NSString *trimmed = [proxyBaseURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [[NSUserDefaults standardUserDefaults] setObject:(trimmed ?: @"") forKey:kKeyProxyBaseURL];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCConfigDidChangeNotification object:self];
}

- (NSString *)customClientID {
    return [[NSUserDefaults standardUserDefaults] stringForKey:kKeyCustomClientID] ?: @"";
}

- (void)setCustomClientID:(NSString *)customClientID {
    NSString *trimmed = [customClientID stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [[NSUserDefaults standardUserDefaults] setObject:(trimmed ?: @"") forKey:kKeyCustomClientID];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCConfigDidChangeNotification object:self];
}

- (NSString *)cachedClientID {
    return [[NSUserDefaults standardUserDefaults] stringForKey:kKeyCachedClientID] ?: @"";
}

- (void)setCachedClientID:(NSString *)cachedClientID {
    [[NSUserDefaults standardUserDefaults] setObject:(cachedClientID ?: @"") forKey:kKeyCachedClientID];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (BOOL)allowInsecureHTTPS {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kKeyAllowInsecureHTTPS];
}

- (void)setAllowInsecureHTTPS:(BOOL)allowInsecureHTTPS {
    [[NSUserDefaults standardUserDefaults] setBool:allowInsecureHTTPS forKey:kKeyAllowInsecureHTTPS];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (NSString *)normalizedProxyBaseURL {
    NSString *raw = [self.proxyBaseURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (raw.length == 0) {
        return nil;
    }
    if (![raw hasPrefix:@"http://"] && ![raw hasPrefix:@"https://"]) {
        raw = [@"http://" stringByAppendingString:raw];
    }
    while ([raw hasSuffix:@"/"]) {
        raw = [raw substringToIndex:raw.length - 1];
    }
    return raw;
}

- (BOOL)isProxyConfiguredAndEnabled {
    return self.useProxyMode && ([self normalizedProxyBaseURL].length > 0);
}

- (NSString *)effectiveClientID {
    if (self.customClientID.length > 0) {
        return self.customClientID;
    }
    if (self.cachedClientID.length > 0) {
        return self.cachedClientID;
    }
    return nil;
}

@end
