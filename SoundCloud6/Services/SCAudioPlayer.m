//
//  SCAudioPlayer.m
//  SoundCloud6
//

#import "SCAudioPlayer.h"
#import <math.h>
#import <stdlib.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import "SCAPIClient.h"
#import "SCImageLoader.h"
#import "SCFavoritesManager.h"
#import "SCURLFetcher.h"
#import "SCConfig.h"
#import "SCLocalHLSProxy.h"

NSString *const SCAudioPlayerTrackDidChangeNotification   = @"SCAudioPlayerTrackDidChangeNotification";
NSString *const SCAudioPlayerArtworkDidUpdateNotification = @"SCAudioPlayerArtworkDidUpdateNotification";
NSString *const SCAudioPlayerStateDidChangeNotification   = @"SCAudioPlayerStateDidChangeNotification";
NSString *const SCAudioPlayerTimeDidUpdateNotification    = @"SCAudioPlayerTimeDidUpdateNotification";
NSString *const SCAudioPlayerQueueDidChangeNotification   = @"SCAudioPlayerQueueDidChangeNotification";
NSString *const SCAudioPlayerErrorNotification            = @"SCAudioPlayerErrorNotification";

static void *kSCPlayerItemStatusContext        = &kSCPlayerItemStatusContext;
static void *kSCPlayerItemBufferEmptyContext   = &kSCPlayerItemBufferEmptyContext;
static void *kSCPlayerItemLikelyToKeepUpContext = &kSCPlayerItemLikelyToKeepUpContext;

@interface SCAudioPlayer ()
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, strong) AVPlayerItem *currentItem;
@property (nonatomic, strong) id timeObserver;
@property (nonatomic, assign) BOOL observingItem;

@property (nonatomic, strong, readwrite) SCTrack *currentTrack;
@property (nonatomic, strong, readwrite) UIImage *currentArtwork;
@property (nonatomic, strong) NSMutableArray *internalQueue;
@property (nonatomic, assign, readwrite) NSInteger currentIndex;
@property (nonatomic, assign, readwrite) SCPlayerState state;
@property (nonatomic, assign, readwrite) NSTimeInterval currentTime;
@property (nonatomic, assign, readwrite) NSTimeInterval duration;
@property (nonatomic, copy, readwrite) NSString *lastErrorMessage;

@property (nonatomic, assign) NSUInteger loadGeneration;
@property (nonatomic, strong) SCURLFetcher *artworkFetcher;
@property (nonatomic, assign) BOOL shouldResumeAfterInterruption;
@property (nonatomic, assign) BOOL isSeeking;

@property (nonatomic, strong) NSTimer *sleepTimer;
@property (nonatomic, strong) NSDate *sleepFireDate;
@end

@implementation SCAudioPlayer

+ (instancetype)sharedPlayer {
    static SCAudioPlayer *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[SCAudioPlayer alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        _internalQueue = [NSMutableArray array];
        _currentIndex = -1;
        _state = SCPlayerStateStopped;
        _repeatMode = SCRepeatModeOff;
        _shuffleEnabled = NO;

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self
               selector:@selector(handleAudioInterruption:)
                   name:AVAudioSessionInterruptionNotification
                 object:[AVAudioSession sharedInstance]];
        [nc addObserver:self
               selector:@selector(handleRouteChange:)
                   name:AVAudioSessionRouteChangeNotification
                 object:[AVAudioSession sharedInstance]];
    }
    return self;
}

- (void)dealloc {
    [self teardownCurrentPlayer];
    [self.sleepTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (NSArray *)queue {
    return [self.internalQueue copy];
}

- (NSTimeInterval)sleepTimerRemaining {
    if (!self.sleepFireDate) return 0;
    NSTimeInterval rem = [self.sleepFireDate timeIntervalSinceNow];
    return rem > 0 ? rem : 0;
}

#pragma mark - Audio Session & Remote Controls

- (void)configureAudioSession {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *error = nil;
    [session setCategory:AVAudioSessionCategoryPlayback error:&error];
    [session setActive:YES error:&error];
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
}

- (void)handleAudioInterruption:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    NSUInteger type = [info[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
    if (type == AVAudioSessionInterruptionTypeBegan) {
        self.shouldResumeAfterInterruption = (self.state == SCPlayerStatePlaying || self.state == SCPlayerStateBuffering);
        if (self.shouldResumeAfterInterruption) {
            [self pause];
        }
    } else if (type == AVAudioSessionInterruptionTypeEnded) {
        NSUInteger options = [info[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue];
        if ((options & AVAudioSessionInterruptionOptionShouldResume) && self.shouldResumeAfterInterruption) {
            self.shouldResumeAfterInterruption = NO;
            [self configureAudioSession];
            [self play];
        }
    }
}

- (void)handleRouteChange:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    NSUInteger reason = [info[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
    if (reason == AVAudioSessionRouteChangeReasonOldDeviceUnavailable) {
        // Headphones unplugged -> pause music (standard iOS Music app behavior)
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.state == SCPlayerStatePlaying || self.state == SCPlayerStateBuffering) {
                [self pause];
            }
        });
    }
}

- (void)handleRemoteControlEvent:(UIEvent *)event {
    if (event.type != UIEventTypeRemoteControl) return;
    switch (event.subtype) {
        case UIEventSubtypeRemoteControlPlay:
            [self play];
            break;
        case UIEventSubtypeRemoteControlPause:
            [self pause];
            break;
        case UIEventSubtypeRemoteControlTogglePlayPause:
            [self togglePlayPause];
            break;
        case UIEventSubtypeRemoteControlNextTrack:
            [self nextTrack];
            break;
        case UIEventSubtypeRemoteControlPreviousTrack:
            [self previousTrack];
            break;
        case UIEventSubtypeRemoteControlStop:
            [self stop];
            break;
        default:
            break;
    }
}

#pragma mark - Lock Screen Now Playing Info (iOS 5/6)

- (void)updateNowPlayingInfo {
    if (!self.currentTrack) {
        [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil;
        return;
    }

    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[MPMediaItemPropertyTitle] = self.currentTrack.title ?: @"SoundCloud";
    info[MPMediaItemPropertyArtist] = self.currentTrack.artist ?: @"SoundCloud";
    info[MPMediaItemPropertyAlbumTitle] = @"SoundCloud";

    NSTimeInterval dur = (self.duration > 0) ? self.duration : self.currentTrack.duration;
    if (dur > 0) {
        info[MPMediaItemPropertyPlaybackDuration] = @(dur);
    }
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(MAX(0.0, self.currentTime));

    BOOL isActuallyPlaying = (self.state == SCPlayerStatePlaying);
    info[MPNowPlayingInfoPropertyPlaybackRate] = isActuallyPlaying ? @(1.0) : @(0.0);

    UIImage *art = self.currentArtwork ?: [[SCImageLoader sharedLoader] placeholderArtwork];
    if (art) {
        // iOS 6 uses initWithImage: (initWithBoundsSize:requestHandler: is iOS 10+)
        MPMediaItemArtwork *mpArt = [[MPMediaItemArtwork alloc] initWithImage:art];
        if (mpArt) {
            info[MPMediaItemPropertyArtwork] = mpArt;
        }
    }

    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
}

#pragma mark - Playback Control

- (void)playTrack:(SCTrack *)track inQueue:(NSArray *)tracks {
    if (!track) return;

    [self.internalQueue removeAllObjects];
    if (tracks.count > 0) {
        for (SCTrack *t in tracks) {
            [self.internalQueue addObject:[t copy]];
        }
    } else {
        [self.internalQueue addObject:[track copy]];
    }

    NSInteger foundIdx = 0;
    for (NSUInteger i = 0; i < self.internalQueue.count; i++) {
        if ([self.internalQueue[i] isEqualToTrack:track]) {
            foundIdx = (NSInteger)i;
            break;
        }
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerQueueDidChangeNotification object:self];
    [self playQueueAtIndex:foundIdx];
}

- (void)playQueueAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.internalQueue.count) {
        return;
    }

    [self configureAudioSession];
    [self teardownCurrentPlayer];
    [self.artworkFetcher cancel];
    self.artworkFetcher = nil;

    self.loadGeneration++;
    NSUInteger gen = self.loadGeneration;

    self.currentIndex = index;
    SCTrack *track = self.internalQueue[(NSUInteger)index];
    self.currentTrack = track;
    self.currentTime = 0;
    self.duration = track.duration;
    self.lastErrorMessage = nil;
    self.state = SCPlayerStateLoading;

    // Immediately load cached artwork (or placeholder) so Lock Screen & UI show artwork right away
    UIImage *cachedArt = [[SCImageLoader sharedLoader] cachedImageForTrack:track large:YES]
                      ?: [[SCImageLoader sharedLoader] cachedImageForTrack:track large:NO];
    self.currentArtwork = cachedArt ?: [[SCImageLoader sharedLoader] placeholderArtwork];

    [[SCFavoritesManager sharedManager] recordPlayedTrack:track];
    [self updateNowPlayingInfo];

    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerTrackDidChangeNotification object:self];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];

    // Fetch high-res artwork for Now Playing screen & Lock Screen
    __weak typeof(self) weakSelf = self;
    self.artworkFetcher = [[SCImageLoader sharedLoader] loadArtworkForTrack:track large:YES completion:^(UIImage *image, BOOL fromCache) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.loadGeneration != gen) return;
        if (image) {
            strongSelf.currentArtwork = image;
            [strongSelf updateNowPlayingInfo];
            [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerArtworkDidUpdateNotification object:strongSelf];
        }
    }];

    // Resolve stream URL (fresh transcoding URL in Direct Mode, or Proxy HTTP stream in Proxy Mode)
    [[SCAPIClient sharedClient] fetchStreamURLForTrack:track completion:^(NSURL *streamURL, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.loadGeneration != gen) return;

        if (error || !streamURL) {
            strongSelf.state = SCPlayerStateError;
            strongSelf.lastErrorMessage = error.localizedDescription ?: @"Không thể lấy luồng phát nhạc.";
            [strongSelf updateNowPlayingInfo];
            [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:strongSelf];
            [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerErrorNotification
                                                                object:strongSelf
                                                              userInfo:@{@"message": strongSelf.lastErrorMessage}];
            return;
        }

        NSURL *playableURL = streamURL;
        if (![SCConfig sharedConfig].isProxyConfiguredAndEnabled) {
            NSString *abs = [streamURL.absoluteString lowercaseString];
            if ([abs rangeOfString:@".m3u8"].location != NSNotFound || [track.streamProtocol isEqualToString:@"hls"]) {
                playableURL = [[SCLocalHLSProxy sharedProxy] localURLForRemoteHLSURL:streamURL] ?: streamURL;
            }
        }

        [strongSelf startAVPlayerWithURL:playableURL generation:gen];
    }];
}

- (void)startAVPlayerWithURL:(NSURL *)streamURL generation:(NSUInteger)gen {
    if (self.loadGeneration != gen) return;

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:streamURL options:nil];
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
    self.currentItem = item;

    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:kSCPlayerItemStatusContext];
    [item addObserver:self forKeyPath:@"playbackBufferEmpty" options:NSKeyValueObservingOptionNew context:kSCPlayerItemBufferEmptyContext];
    [item addObserver:self forKeyPath:@"playbackLikelyToKeepUp" options:NSKeyValueObservingOptionNew context:kSCPlayerItemLikelyToKeepUpContext];
    self.observingItem = YES;

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(playerItemDidPlayToEnd:) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
    [nc addObserver:self selector:@selector(playerItemFailedToPlayToEnd:) name:AVPlayerItemFailedToPlayToEndTimeNotification object:item];

    self.player = [AVPlayer playerWithPlayerItem:item];

    __weak typeof(self) weakSelf = self;
    self.timeObserver = [self.player addPeriodicTimeObserverForInterval:CMTimeMake(1, 2)
                                                                  queue:dispatch_get_main_queue()
                                                             usingBlock:^(CMTime time) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.isSeeking) return;
        double sec = CMTimeGetSeconds(time);
        if (!isnan(sec) && !isinf(sec) && sec >= 0) {
            strongSelf.currentTime = sec;
        }
        CMTime itemDur = strongSelf.currentItem.duration;
        if (CMTIME_IS_NUMERIC(itemDur)) {
            double d = CMTimeGetSeconds(itemDur);
            if (!isnan(d) && !isinf(d) && d > 0) {
                strongSelf.duration = d;
            }
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerTimeDidUpdateNotification object:strongSelf];
    }];

    [self.player play];
    self.state = SCPlayerStateBuffering;
    [self updateNowPlayingInfo];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
}

- (void)teardownCurrentPlayer {
    if (self.timeObserver && self.player) {
        [self.player removeTimeObserver:self.timeObserver];
        self.timeObserver = nil;
    }
    if (self.currentItem) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:self.currentItem];
        [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemFailedToPlayToEndTimeNotification object:self.currentItem];
        if (self.observingItem) {
            @try {
                [self.currentItem removeObserver:self forKeyPath:@"status" context:kSCPlayerItemStatusContext];
                [self.currentItem removeObserver:self forKeyPath:@"playbackBufferEmpty" context:kSCPlayerItemBufferEmptyContext];
                [self.currentItem removeObserver:self forKeyPath:@"playbackLikelyToKeepUp" context:kSCPlayerItemLikelyToKeepUpContext];
            } @catch (NSException *ex) {
                // Safe guard
            }
            self.observingItem = NO;
        }
        self.currentItem = nil;
    }
    if (self.player) {
        [self.player pause];
        self.player = nil;
    }
}

#pragma mark - KVO & Playback End

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    if (object != self.currentItem) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        if (object != self.currentItem) return;

        if (context == kSCPlayerItemStatusContext) {
            AVPlayerItemStatus status = self.currentItem.status;
            if (status == AVPlayerItemStatusReadyToPlay) {
                CMTime itemDur = self.currentItem.duration;
                if (CMTIME_IS_NUMERIC(itemDur)) {
                    double d = CMTimeGetSeconds(itemDur);
                    if (!isnan(d) && !isinf(d) && d > 0) {
                        self.duration = d;
                    }
                }
                if (self.player.rate > 0.0f) {
                    self.state = SCPlayerStatePlaying;
                } else {
                    self.state = SCPlayerStatePaused;
                }
                [self updateNowPlayingInfo];
                [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
            } else if (status == AVPlayerItemStatusFailed) {
                NSError *err = self.currentItem.error;
                self.state = SCPlayerStateError;
                self.lastErrorMessage = err.localizedDescription ?: @"Lỗi phát luồng âm thanh (AVPlayer). Hãy thử Chế độ Proxy trong Cài đặt.";
                [self updateNowPlayingInfo];
                [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
                [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerErrorNotification
                                                                    object:self
                                                                  userInfo:@{@"message": self.lastErrorMessage}];
            }
        } else if (context == kSCPlayerItemBufferEmptyContext) {
            if (self.currentItem.playbackBufferEmpty && self.player.rate > 0.0f) {
                self.state = SCPlayerStateBuffering;
                [self updateNowPlayingInfo];
                [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
            }
        } else if (context == kSCPlayerItemLikelyToKeepUpContext) {
            if (self.currentItem.playbackLikelyToKeepUp && self.state == SCPlayerStateBuffering) {
                [self.player play];
                self.state = SCPlayerStatePlaying;
                [self updateNowPlayingInfo];
                [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
            }
        }
    });
}

- (void)playerItemDidPlayToEnd:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.repeatMode == SCRepeatModeOne) {
            [self seekToTime:0];
            [self play];
            return;
        }
        if (self.internalQueue.count == 0) {
            [self stop];
            return;
        }
        if (self.shuffleEnabled && self.internalQueue.count > 1) {
            NSInteger nextIdx = self.currentIndex;
            while (nextIdx == self.currentIndex) {
                nextIdx = (NSInteger)arc4random_uniform((u_int32_t)self.internalQueue.count);
            }
            [self playQueueAtIndex:nextIdx];
            return;
        }
        NSInteger nextIdx = self.currentIndex + 1;
        if (nextIdx < (NSInteger)self.internalQueue.count) {
            [self playQueueAtIndex:nextIdx];
        } else if (self.repeatMode == SCRepeatModeAll) {
            [self playQueueAtIndex:0];
        } else {
            self.state = SCPlayerStatePaused;
            self.currentTime = 0;
            [self.player seekToTime:kCMTimeZero];
            [self updateNowPlayingInfo];
            [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
            [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerTimeDidUpdateNotification object:self];
        }
    });
}

- (void)playerItemFailedToPlayToEnd:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSError *err = note.userInfo[AVPlayerItemFailedToPlayToEndTimeErrorKey];
        self.state = SCPlayerStateError;
        self.lastErrorMessage = err.localizedDescription ?: @"Luồng âm thanh bị gián đoạn.";
        [self updateNowPlayingInfo];
        [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
        [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerErrorNotification
                                                            object:self
                                                          userInfo:@{@"message": self.lastErrorMessage}];
    });
}

#pragma mark - Transport Actions

- (void)play {
    if (!self.currentTrack) return;
    if (!self.player) {
        if (self.currentIndex >= 0 && self.currentIndex < (NSInteger)self.internalQueue.count) {
            [self playQueueAtIndex:self.currentIndex];
        }
        return;
    }
    [self configureAudioSession];
    [self.player play];
    self.state = (self.currentItem.status == AVPlayerItemStatusReadyToPlay) ? SCPlayerStatePlaying : SCPlayerStateBuffering;
    [self updateNowPlayingInfo];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
}

- (void)pause {
    if (!self.player) return;
    [self.player pause];
    self.state = SCPlayerStatePaused;
    [self updateNowPlayingInfo];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
}

- (void)togglePlayPause {
    if (self.state == SCPlayerStatePlaying || self.state == SCPlayerStateBuffering) {
        [self pause];
    } else if (self.state == SCPlayerStateError && self.currentIndex >= 0) {
        [self playQueueAtIndex:self.currentIndex];
    } else {
        [self play];
    }
}

- (void)stop {
    self.loadGeneration++;
    [self teardownCurrentPlayer];
    self.state = SCPlayerStateStopped;
    self.currentTime = 0;
    [self updateNowPlayingInfo];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
}

- (void)nextTrack {
    if (self.internalQueue.count == 0) return;
    if (self.shuffleEnabled && self.internalQueue.count > 1) {
        NSInteger nextIdx = self.currentIndex;
        while (nextIdx == self.currentIndex) {
            nextIdx = (NSInteger)arc4random_uniform((u_int32_t)self.internalQueue.count);
        }
        [self playQueueAtIndex:nextIdx];
        return;
    }
    NSInteger nextIdx = self.currentIndex + 1;
    if (nextIdx >= (NSInteger)self.internalQueue.count) {
        nextIdx = 0;
    }
    [self playQueueAtIndex:nextIdx];
}

- (void)previousTrack {
    if (self.internalQueue.count == 0) return;
    if (self.currentTime > 3.0) {
        [self seekToTime:0];
        return;
    }
    NSInteger prevIdx = self.currentIndex - 1;
    if (prevIdx < 0) {
        prevIdx = (NSInteger)self.internalQueue.count - 1;
    }
    [self playQueueAtIndex:prevIdx];
}

- (void)seekToTime:(NSTimeInterval)seconds {
    if (!self.player || !self.currentItem) return;
    NSTimeInterval clamped = MAX(0.0, seconds);
    if (self.duration > 0) {
        clamped = MIN(clamped, self.duration);
    }
    self.isSeeking = YES;
    self.currentTime = clamped;
    CMTime target = CMTimeMakeWithSeconds(clamped, NSEC_PER_SEC);
    __weak typeof(self) weakSelf = self;
    [self.player seekToTime:target completionHandler:^(BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.isSeeking = NO;
        [strongSelf updateNowPlayingInfo];
        [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerTimeDidUpdateNotification object:strongSelf];
    }];
}

- (SCRepeatMode)cycleRepeatMode {
    if (self.repeatMode == SCRepeatModeOff) {
        self.repeatMode = SCRepeatModeAll;
    } else if (self.repeatMode == SCRepeatModeAll) {
        self.repeatMode = SCRepeatModeOne;
    } else {
        self.repeatMode = SCRepeatModeOff;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
    return self.repeatMode;
}

- (BOOL)toggleShuffle {
    self.shuffleEnabled = !self.shuffleEnabled;
    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
    return self.shuffleEnabled;
}

#pragma mark - Sleep Timer

- (void)setSleepTimerMinutes:(NSInteger)minutes {
    [self.sleepTimer invalidate];
    self.sleepTimer = nil;
    self.sleepFireDate = nil;

    if (minutes > 0) {
        NSTimeInterval interval = minutes * 60.0;
        self.sleepFireDate = [NSDate dateWithTimeIntervalSinceNow:interval];
        self.sleepTimer = [NSTimer timerWithTimeInterval:interval
                                                  target:self
                                                selector:@selector(sleepTimerFired:)
                                                userInfo:nil
                                                 repeats:NO];
        [[NSRunLoop mainRunLoop] addTimer:self.sleepTimer forMode:NSRunLoopCommonModes];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:SCAudioPlayerStateDidChangeNotification object:self];
}

- (void)sleepTimerFired:(NSTimer *)timer {
    self.sleepTimer = nil;
    self.sleepFireDate = nil;
    [self pause];
}

@end
