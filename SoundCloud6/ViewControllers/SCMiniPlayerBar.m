//
//  SCMiniPlayerBar.m
//  SoundCloud6
//

#import "SCMiniPlayerBar.h"
#import <QuartzCore/QuartzCore.h>
#import "SCAudioPlayer.h"
#import "SCUIHelpers.h"

@interface SCMiniPlayerBar ()
@property (nonatomic, strong) UIImageView *thumbView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *nextButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIView *progressTrack;
@property (nonatomic, strong) UIView *progressFill;
@end

@implementation SCMiniPlayerBar

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [SCUIHelpers darkBarColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;

        UIView *topLine = [[UIView alloc] initWithFrame:CGRectMake(0, 0, frame.size.width, 1.0f)];
        topLine.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.65f];
        topLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self addSubview:topLine];

        _progressTrack = [[UIView alloc] initWithFrame:CGRectMake(0, 1, frame.size.width, 2.0f)];
        _progressTrack.backgroundColor = [UIColor colorWithWhite:0.25f alpha:1.0f];
        _progressTrack.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self addSubview:_progressTrack];

        _progressFill = [[UIView alloc] initWithFrame:CGRectMake(0, 1, 0, 2.0f)];
        _progressFill.backgroundColor = [SCUIHelpers soundCloudOrange];
        [self addSubview:_progressFill];

        UIButton *tapArea = [UIButton buttonWithType:UIButtonTypeCustom];
        tapArea.frame = CGRectMake(0, 3, frame.size.width - 84, frame.size.height - 3);
        tapArea.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [tapArea addTarget:self action:@selector(openPlayerTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:tapArea];

        _thumbView = [[UIImageView alloc] initWithFrame:CGRectMake(8, 8, 36, 36)];
        _thumbView.contentMode = UIViewContentModeScaleAspectFill;
        _thumbView.clipsToBounds = YES;
        _thumbView.layer.cornerRadius = 4.0f;
        _thumbView.userInteractionEnabled = NO;
        [self addSubview:_thumbView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(52, 8, frame.size.width - 142, 18)];
        _titleLabel.font = [UIFont boldSystemFontOfSize:13.0f];
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _titleLabel.userInteractionEnabled = NO;
        [self addSubview:_titleLabel];

        _artistLabel = [[UILabel alloc] initWithFrame:CGRectMake(52, 27, frame.size.width - 142, 15)];
        _artistLabel.font = [UIFont systemFontOfSize:11.0f];
        _artistLabel.textColor = [UIColor colorWithWhite:0.72f alpha:1.0f];
        _artistLabel.backgroundColor = [UIColor clearColor];
        _artistLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _artistLabel.userInteractionEnabled = NO;
        [self addSubview:_artistLabel];

        _playPauseButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _playPauseButton.frame = CGRectMake(frame.size.width - 82, 6, 40, 40);
        _playPauseButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [_playPauseButton setImage:[SCUIHelpers playIconWithSize:20.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
        [_playPauseButton addTarget:self action:@selector(playPauseTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_playPauseButton];

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
        _spinner.center = _playPauseButton.center;
        _spinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        _spinner.hidesWhenStopped = YES;
        [self addSubview:_spinner];

        _nextButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _nextButton.frame = CGRectMake(frame.size.width - 42, 6, 38, 40);
        _nextButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [_nextButton setImage:[SCUIHelpers nextIconWithSize:18.0f color:[UIColor colorWithWhite:0.85f alpha:1.0f]] forState:UIControlStateNormal];
        [_nextButton addTarget:self action:@selector(nextTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_nextButton];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(refreshState) name:SCAudioPlayerTrackDidChangeNotification object:nil];
        [nc addObserver:self selector:@selector(refreshState) name:SCAudioPlayerArtworkDidUpdateNotification object:nil];
        [nc addObserver:self selector:@selector(refreshState) name:SCAudioPlayerStateDidChangeNotification object:nil];
        [nc addObserver:self selector:@selector(updateProgress) name:SCAudioPlayerTimeDidUpdateNotification object:nil];

        [self refreshState];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)refreshState {
    SCAudioPlayer *player = [SCAudioPlayer sharedPlayer];
    SCTrack *track = player.currentTrack;
    if (!track) {
        self.hidden = YES;
        return;
    }
    self.hidden = NO;
    self.thumbView.image = player.currentArtwork;
    self.titleLabel.text = track.title;
    self.artistLabel.text = track.artist;

    BOOL busy = (player.state == SCPlayerStateLoading || player.state == SCPlayerStateBuffering);
    if (busy) {
        self.playPauseButton.hidden = YES;
        [self.spinner startAnimating];
    } else {
        [self.spinner stopAnimating];
        self.playPauseButton.hidden = NO;
        UIImage *icon = (player.state == SCPlayerStatePlaying)
            ? [SCUIHelpers pauseIconWithSize:20.0f color:[UIColor whiteColor]]
            : [SCUIHelpers playIconWithSize:20.0f color:[UIColor whiteColor]];
        [self.playPauseButton setImage:icon forState:UIControlStateNormal];
    }
    [self updateProgress];
}

- (void)updateProgress {
    SCAudioPlayer *player = [SCAudioPlayer sharedPlayer];
    CGFloat ratio = 0.0f;
    if (player.duration > 0) {
        ratio = (CGFloat)MIN(1.0, MAX(0.0, player.currentTime / player.duration));
    }
    CGRect f = self.progressFill.frame;
    f.size.width = self.bounds.size.width * ratio;
    self.progressFill.frame = f;
}

- (void)openPlayerTapped:(id)sender {
    if ([self.delegate respondsToSelector:@selector(miniPlayerBarDidTapOpenPlayer:)]) {
        [self.delegate miniPlayerBarDidTapOpenPlayer:self];
    }
}

- (void)playPauseTapped:(id)sender {
    [[SCAudioPlayer sharedPlayer] togglePlayPause];
}

- (void)nextTapped:(id)sender {
    [[SCAudioPlayer sharedPlayer] nextTrack];
}

@end
