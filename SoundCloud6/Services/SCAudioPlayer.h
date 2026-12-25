//
//  SCAudioPlayer.h
//  SoundCloud6
//
//  Core AVPlayer audio engine for iOS 6.1.3:
//  - Background audio (AVAudioSessionCategoryPlayback)
//  - Lock Screen metadata & thumbnail artwork (MPNowPlayingInfoCenter + MPMediaItemArtwork)
//  - Lock Screen & headset Remote Controls (UIEventSubtypeRemoteControl*)
//  - Queue, Shuffle, Repeat (Off / All / One), Seeking, Sleep Timer
//

#import <UIKit/UIKit.h>
#import "SCTrack.h"

extern NSString *const SCAudioPlayerTrackDidChangeNotification;
extern NSString *const SCAudioPlayerArtworkDidUpdateNotification;
extern NSString *const SCAudioPlayerStateDidChangeNotification;
extern NSString *const SCAudioPlayerTimeDidUpdateNotification;
extern NSString *const SCAudioPlayerQueueDidChangeNotification;
extern NSString *const SCAudioPlayerErrorNotification;

typedef enum {
    SCPlayerStateStopped = 0,
    SCPlayerStateLoading,
    SCPlayerStatePlaying,
    SCPlayerStatePaused,
    SCPlayerStateBuffering,
    SCPlayerStateError
} SCPlayerState;

typedef enum {
    SCRepeatModeOff = 0,
    SCRepeatModeAll,
    SCRepeatModeOne
} SCRepeatMode;

@interface SCAudioPlayer : NSObject

+ (instancetype)sharedPlayer;

@property (nonatomic, strong, readonly) SCTrack *currentTrack;
@property (nonatomic, strong, readonly) UIImage *currentArtwork;
@property (nonatomic, copy, readonly) NSArray *queue;
@property (nonatomic, assign, readonly) NSInteger currentIndex;

@property (nonatomic, assign, readonly) SCPlayerState state;
@property (nonatomic, assign) SCRepeatMode repeatMode;
@property (nonatomic, assign) BOOL shuffleEnabled;

@property (nonatomic, assign, readonly) NSTimeInterval currentTime;
@property (nonatomic, assign, readonly) NSTimeInterval duration;
@property (nonatomic, copy, readonly) NSString *lastErrorMessage;
@property (nonatomic, assign, readonly) NSTimeInterval sleepTimerRemaining;

- (void)configureAudioSession;

- (void)playTrack:(SCTrack *)track inQueue:(NSArray *)tracks;
- (void)playQueueAtIndex:(NSInteger)index;
- (void)play;
- (void)pause;
- (void)togglePlayPause;
- (void)stop;
- (void)nextTrack;
- (void)previousTrack;
- (void)seekToTime:(NSTimeInterval)seconds;

- (SCRepeatMode)cycleRepeatMode;
- (BOOL)toggleShuffle;

// 0 minutes cancels sleep timer
- (void)setSleepTimerMinutes:(NSInteger)minutes;

// Called from AppDelegate / Root VC remoteControlReceivedWithEvent:
- (void)handleRemoteControlEvent:(UIEvent *)event;

@end
