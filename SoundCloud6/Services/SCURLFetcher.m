//
//  SCURLFetcher.m
//  SoundCloud6
//

#import "SCURLFetcher.h"
#import "SCConfig.h"

@interface SCURLFetcher () <NSURLConnectionDataDelegate>
@property (nonatomic, strong) NSURLConnection *connection;
@property (nonatomic, strong) NSMutableData *receivedData;
@property (nonatomic, assign) NSInteger statusCode;
@property (nonatomic, copy) SCURLFetcherCompletion completion;
@property (nonatomic, copy) SCRedirectCompletion redirectCompletion;
@property (nonatomic, assign) BOOL redirectOnly;
@property (nonatomic, strong) NSURL *lastURL;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, strong) SCURLFetcher *selfRetain;
@end

@implementation SCURLFetcher

+ (NSString *)defaultUserAgent {
    // Desktop User-Agent ensures soundcloud.com returns desktop asset bundles (a-v2.sndcdn.com)
    // instead of the mobile Next.js site (m.sndcdn.com) during client_id extraction.
    return @"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
}

+ (instancetype)fetchURL:(NSURL *)url
                 headers:(NSDictionary *)headers
                 timeout:(NSTimeInterval)timeout
              completion:(SCURLFetcherCompletion)completion {
    if (!url) {
        if (completion) {
            NSError *err = [NSError errorWithDomain:@"SCURLFetcher"
                                               code:-1
                                           userInfo:@{NSLocalizedDescriptionKey: @"URL không hợp lệ."}];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, 0, err);
            });
        }
        return nil;
    }

    SCURLFetcher *fetcher = [[SCURLFetcher alloc] init];
    fetcher.completion = completion;
    fetcher.receivedData = [NSMutableData data];
    fetcher.lastURL = url;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:(timeout > 0 ? timeout : 20.0)];
    [request setValue:[self defaultUserAgent] forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"*/*" forHTTPHeaderField:@"Accept"];

    for (NSString *key in headers) {
        [request setValue:headers[key] forHTTPHeaderField:key];
    }

    dispatch_block_t startBlock = ^{
        fetcher.selfRetain = fetcher;
        NSURLConnection *conn = [[NSURLConnection alloc] initWithRequest:request delegate:fetcher startImmediately:NO];
        fetcher.connection = conn;
        [conn scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        [conn start];
    };

    if ([NSThread isMainThread]) {
        startBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), startBlock);
    }

    return fetcher;
}

+ (instancetype)resolveRedirectURL:(NSURL *)url
                           timeout:(NSTimeInterval)timeout
                        completion:(SCRedirectCompletion)completion {
    if (!url) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, [NSError errorWithDomain:@"SCURLFetcher"
                                                    code:-1
                                                userInfo:@{NSLocalizedDescriptionKey: @"URL không hợp lệ."}]);
            });
        }
        return nil;
    }

    SCURLFetcher *fetcher = [[SCURLFetcher alloc] init];
    fetcher.redirectOnly = YES;
    fetcher.redirectCompletion = completion;
    fetcher.lastURL = url;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:(timeout > 0 ? timeout : 15.0)];
    [request setValue:[self defaultUserAgent] forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"*/*" forHTTPHeaderField:@"Accept"];

    dispatch_block_t startBlock = ^{
        fetcher.selfRetain = fetcher;
        NSURLConnection *conn = [[NSURLConnection alloc] initWithRequest:request delegate:fetcher startImmediately:NO];
        fetcher.connection = conn;
        [conn scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        [conn start];
    };

    if ([NSThread isMainThread]) {
        startBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), startBlock);
    }

    return fetcher;
}

- (void)cancel {
    dispatch_block_t cancelBlock = ^{
        if (self.finished) return;
        self.finished = YES;
        [self.connection cancel];
        self.connection = nil;
        self.completion = nil;
        self.redirectCompletion = nil;
        self.selfRetain = nil;
    };
    if ([NSThread isMainThread]) {
        cancelBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), cancelBlock);
    }
}

#pragma mark - NSURLConnectionDelegate

- (void)connection:(NSURLConnection *)connection willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    if ([challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust]) {
        if ([SCConfig sharedConfig].allowInsecureHTTPS && challenge.protectionSpace.serverTrust != NULL) {
            NSURLCredential *cred = [NSURLCredential credentialForTrust:challenge.protectionSpace.serverTrust];
            [challenge.sender useCredential:cred forAuthenticationChallenge:challenge];
            return;
        }
    }
    [challenge.sender performDefaultHandlingForAuthenticationChallenge:challenge];
}

- (NSURLRequest *)connection:(NSURLConnection *)connection
             willSendRequest:(NSURLRequest *)request
            redirectResponse:(NSURLResponse *)response {
    if (request.URL) {
        self.lastURL = request.URL;
        if (self.redirectOnly && response != nil) {
            NSString *host = [request.URL.host lowercaseString];
            if (host.length > 0 &&
                [host rangeOfString:@"on.soundcloud.com"].location == NSNotFound &&
                [host rangeOfString:@"snd.sc"].location == NSNotFound) {
                // Reached destination soundcloud.com URL — finish immediately without downloading HTML body
                NSURL *dest = request.URL;
                if (!self.finished) {
                    self.finished = YES;
                    SCRedirectCompletion rblock = self.redirectCompletion;
                    [self.connection cancel];
                    self.connection = nil;
                    self.redirectCompletion = nil;
                    self.selfRetain = nil;
                    if (rblock) {
                        rblock(dest, nil);
                    }
                }
                return nil;
            }
        }
    }
    return request;
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (response.URL) {
        self.lastURL = response.URL;
    }
    if (self.redirectOnly) {
        if (!self.finished) {
            self.finished = YES;
            SCRedirectCompletion rblock = self.redirectCompletion;
            NSURL *dest = self.lastURL;
            [self.connection cancel];
            self.connection = nil;
            self.redirectCompletion = nil;
            self.selfRetain = nil;
            if (rblock) {
                rblock(dest, nil);
            }
        }
        return;
    }
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        self.statusCode = [(NSHTTPURLResponse *)response statusCode];
    }
    [self.receivedData setLength:0];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (self.redirectOnly) return;
    [self.receivedData appendData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    if (self.finished) return;
    self.finished = YES;
    if (self.redirectOnly) {
        SCRedirectCompletion rblock = self.redirectCompletion;
        NSURL *dest = self.lastURL;
        self.connection = nil;
        self.redirectCompletion = nil;
        self.selfRetain = nil;
        if (rblock) {
            rblock(dest, nil);
        }
        return;
    }
    SCURLFetcherCompletion block = self.completion;
    NSData *data = [self.receivedData copy];
    NSInteger code = self.statusCode;
    self.connection = nil;
    self.completion = nil;
    self.selfRetain = nil;
    if (block) {
        block(data, code, nil);
    }
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    if (self.finished) return;
    self.finished = YES;
    if (self.redirectOnly) {
        SCRedirectCompletion rblock = self.redirectCompletion;
        self.connection = nil;
        self.redirectCompletion = nil;
        self.selfRetain = nil;
        if (rblock) {
            rblock(nil, error);
        }
        return;
    }
    SCURLFetcherCompletion block = self.completion;
    NSInteger code = self.statusCode;
    self.connection = nil;
    self.completion = nil;
    self.selfRetain = nil;
    if (block) {
        block(nil, code, error);
    }
}

@end
