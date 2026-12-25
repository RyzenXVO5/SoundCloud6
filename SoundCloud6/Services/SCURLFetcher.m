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
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, strong) SCURLFetcher *selfRetain;
@end

@implementation SCURLFetcher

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

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:(timeout > 0 ? timeout : 20.0)];
    [request setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 6_1_3 like Mac OS X) AppleWebKit/536.26 (KHTML, like Gecko) Mobile/10B329"
   forHTTPHeaderField:@"User-Agent"];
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

- (void)cancel {
    dispatch_block_t cancelBlock = ^{
        if (self.finished) return;
        self.finished = YES;
        [self.connection cancel];
        self.connection = nil;
        self.completion = nil;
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

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        self.statusCode = [(NSHTTPURLResponse *)response statusCode];
    }
    [self.receivedData setLength:0];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    [self.receivedData appendData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    if (self.finished) return;
    self.finished = YES;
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
