//
//  SCNowPlayingViewController.m
//  SoundCloud6
//

#import "SCNowPlayingViewController.h"
#import <QuartzCore/QuartzCore.h>
#import <MediaPlayer/MediaPlayer.h>
#import "SCAudioPlayer.h"
#import "SCFavoritesManager.h"
#import "SCUIHelpers.h"
#import "SCQueueViewController.h"

@interface SCNowPlayingViewController () <UIActionSheetDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) UIImageView *artworkView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UIButton *favoriteButton;
@property (nonatomic, strong) UISlider *progressSlider;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *remainingLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *repeatButton;
@property (nonatomic, strong) UIButton *prevButton;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIActivityIndicatorView *loadingSpinner;
@property (nonatomic, strong) UIButton *nextButton;
@property (nonatomic, strong) UIButton *shuffleButton;
@property (nonatomic, strong) MPVolumeView *volumeView;
@property (nonatomic, assign) BOOL isDraggingSlider;
@end

@implementation SCNowPlayingViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Đang phát";
    self.view.backgroundColor = [SCUIHelpers playerBackgroundColor];

    // Navigation buttons
    UIBarButtonItem *closeItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng"
                                                                  style:UIBarButtonItemStyleBordered
                                                                 target:self
                                                                 action:@selector(closeTapped:)];
    self.navigationItem.leftBarButtonItem = closeItem;

    UIBarButtonItem *queueItem = [[UIBarButtonItem alloc] initWithTitle:@"Hàng đợi"
                                                                  style:UIBarButtonItemStyleBordered
                                                                 target:self
                                                                 action:@selector(queueTapped:)];
    UIBarButtonItem *timerItem = [[UIBarButtonItem alloc] initWithTitle:@"Hẹn giờ"
                                                                  style:UIBarButtonItemStyleBordered
                                                                 target:self
                                                                 action:@selector(sleepTimerTapped:)];
    self.navigationItem.rightBarButtonItems = @[queueItem, timerItem];

    [self buildSubviews];
    [self registerNotifications];
    [self refreshAllUI];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutControls];
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self becomeFirstResponder];
}

- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    [[SCAudioPlayer sharedPlayer] handleRemoteControlEvent:event];
}

#pragma mark - Subview Construction

- (void)buildSubviews {
    // Artwork container with classic subtle border & shadow
    _artworkView = [[UIImageView alloc] init];
    _artworkView.contentMode = UIViewContentModeScaleAspectFill;
    _artworkView.clipsToBounds = YES;
    _artworkView.layer.cornerRadius = 8.0f;
    _artworkView.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.16f].CGColor;
    _artworkView.layer.borderWidth = 1.0f;
    _artworkView.backgroundColor = [UIColor colorWithWhite:0.18f alpha:1.0f];
    [self.view addSubview:_artworkView];

    // Title & Artist
    _titleLabel = [[UILabel alloc] init];
    _titleLabel.font = [UIFont boldSystemFontOfSize:16.0f];
    _titleLabel.textColor = [UIColor whiteColor];
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.view addSubview:_titleLabel];

    _artistLabel = [[UILabel alloc] init];
    _artistLabel.font = [UIFont systemFontOfSize:13.0f];
    _artistLabel.textColor = [UIColor colorWithWhite:0.72f alpha:1.0f];
    _artistLabel.backgroundColor = [UIColor clearColor];
    _artistLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.view addSubview:_artistLabel];

    // Favorite Heart Button
    _favoriteButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_favoriteButton addTarget:self action:@selector(favoriteTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_favoriteButton];

    // Scrubber Slider
    _progressSlider = [[UISlider alloc] init];
    _progressSlider.minimumValue = 0.0f;
    _progressSlider.maximumValue = 1.0f;
    _progressSlider.minimumTrackTintColor = [SCUIHelpers soundCloudOrange];
    _progressSlider.maximumTrackTintColor = [UIColor colorWithWhite:0.32f alpha:1.0f];
    [_progressSlider addTarget:self action:@selector(sliderTouchDown:) forControlEvents:UIControlEventTouchDown];
    [_progressSlider addTarget:self action:@selector(sliderValueChanged:) forControlEvents:UIControlEventValueChanged];
    [_progressSlider addTarget:self action:@selector(sliderTouchUp:) forControlEvents:(UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel)];
    [self.view addSubview:_progressSlider];

    _elapsedLabel = [[UILabel alloc] init];
    _elapsedLabel.font = [UIFont systemFontOfSize:11.0f];
    _elapsedLabel.textColor = [UIColor colorWithWhite:0.75f alpha:1.0f];
    _elapsedLabel.backgroundColor = [UIColor clearColor];
    _elapsedLabel.text = @"0:00";
    [self.view addSubview:_elapsedLabel];

    _remainingLabel = [[UILabel alloc] init];
    _remainingLabel.font = [UIFont systemFontOfSize:11.0f];
    _remainingLabel.textColor = [UIColor colorWithWhite:0.75f alpha:1.0f];
    _remainingLabel.backgroundColor = [UIColor clearColor];
    _remainingLabel.textAlignment = NSTextAlignmentRight;
    _remainingLabel.text = @"0:00";
    [self.view addSubview:_remainingLabel];

    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = [UIFont systemFontOfSize:11.0f];
    _statusLabel.textColor = [SCUIHelpers soundCloudOrange];
    _statusLabel.backgroundColor = [UIColor clearColor];
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:_statusLabel];

    // Transport Controls
    _repeatButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_repeatButton addTarget:self action:@selector(repeatTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_repeatButton];

    _prevButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_prevButton setImage:[SCUIHelpers prevIconWithSize:26.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_prevButton addTarget:self action:@selector(prevTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_prevButton];

    _playPauseButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _playPauseButton.backgroundColor = [SCUIHelpers soundCloudOrange];
    _playPauseButton.layer.cornerRadius = 29.0f;
    [_playPauseButton addTarget:self action:@selector(playPauseTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_playPauseButton];

    _loadingSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _loadingSpinner.hidesWhenStopped = YES;
    _loadingSpinner.userInteractionEnabled = NO;
    [self.view addSubview:_loadingSpinner];

    _nextButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_nextButton setImage:[SCUIHelpers nextIconWithSize:26.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_nextButton addTarget:self action:@selector(nextTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_nextButton];

    _shuffleButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_shuffleButton addTarget:self action:@selector(shuffleTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_shuffleButton];

    // Native iOS 6 Hardware Volume Slider + AirPlay route button
    _volumeView = [[MPVolumeView alloc] init];
    _volumeView.showsVolumeSlider = YES;
    _volumeView.showsRouteButton = YES;
    [self.view addSubview:_volumeView];
}

- (void)layoutControls {
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;

    // On iPhone 4s (h ~= 416 inside nav bar), artwork is 194x194. On iPhone 5 (h ~= 504), 252x252.
    CGFloat controlsHeight = 204.0f;
    CGFloat availForArt = h - controlsHeight - 16.0f;
    CGFloat artSize = MIN(w - 48.0f, MAX(150.0f, MIN(260.0f, availForArt)));

    CGFloat topY = MAX(8.0f, (h - (artSize + controlsHeight)) * 0.45f);
    self.artworkView.frame = CGRectMake((w - artSize) * 0.5f, topY, artSize, artSize);

    CGFloat y = CGRectGetMaxY(self.artworkView.frame) + 10.0f;

    // Title + Artist + Favorite heart
    self.titleLabel.frame = CGRectMake(16.0f, y, w - 72.0f, 22.0f);
    self.artistLabel.frame = CGRectMake(16.0f, y + 22.0f, w - 72.0f, 18.0f);
    self.favoriteButton.frame = CGRectMake(w - 54.0f, y - 2.0f, 44.0f, 44.0f);

    y += 46.0f;

    // Scrubber & time labels
    self.progressSlider.frame = CGRectMake(16.0f, y, w - 32.0f, 24.0f);
    self.elapsedLabel.frame = CGRectMake(16.0f, y + 24.0f, 64.0f, 16.0f);
    self.remainingLabel.frame = CGRectMake(w - 80.0f, y + 24.0f, 64.0f, 16.0f);
    self.statusLabel.frame = CGRectMake(82.0f, y + 24.0f, w - 164.0f, 16.0f);

    y += 46.0f;

    // Transport buttons centered horizontally
    CGFloat centerX = w * 0.5f;
    CGFloat playSize = 58.0f;
    self.playPauseButton.frame = CGRectMake(centerX - playSize * 0.5f, y, playSize, playSize);
    self.playPauseButton.layer.cornerRadius = playSize * 0.5f;
    self.loadingSpinner.center = self.playPauseButton.center;

    self.prevButton.frame = CGRectMake(centerX - playSize * 0.5f - 58.0f, y + 7.0f, 44.0f, 44.0f);
    self.nextButton.frame = CGRectMake(centerX + playSize * 0.5f + 14.0f, y + 7.0f, 44.0f, 44.0f);

    self.repeatButton.frame = CGRectMake(16.0f, y + 9.0f, 40.0f, 40.0f);
    self.shuffleButton.frame = CGRectMake(w - 56.0f, y + 9.0f, 40.0f, 40.0f);

    y += playSize + 14.0f;

    // Volume slider
    self.volumeView.frame = CGRectMake(20.0f, y, w - 40.0f, 28.0f);
}

#pragma mark - Notifications & Refresh

- (void)registerNotifications {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(refreshAllUI) name:SCAudioPlayerTrackDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(refreshArtwork) name:SCAudioPlayerArtworkDidUpdateNotification object:nil];
    [nc addObserver:self selector:@selector(refreshPlaybackState) name:SCAudioPlayerStateDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(refreshTime) name:SCAudioPlayerTimeDidUpdateNotification object:nil];
    [nc addObserver:self selector:@selector(refreshFavoriteButton) name:SCFavoritesDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(handlePlayerError:) name:SCAudioPlayerErrorNotification object:nil];
}

- (void)refreshAllUI {
    SCAudioPlayer *player = [SCAudioPlayer sharedPlayer];
    SCTrack *track = player.currentTrack;

    self.titleLabel.text = track ? track.title : @"Chưa chọn bài hát";
    self.artistLabel.text = track ? track.artist : @"SoundCloud";
    [self refreshArtwork];
    [self refreshFavoriteButton];
    [self refreshPlaybackState];
    [self refreshTime];
}

- (void)refreshArtwork {
    self.artworkView.image = [SCAudioPlayer sharedPlayer].currentArtwork;
}

- (void)refreshFavoriteButton {
    SCTrack *track = [SCAudioPlayer sharedPlayer].currentTrack;
    BOOL isFav = track ? [[SCFavoritesManager sharedManager] isFavoriteTrack:track] : NO;
    UIImage *img = isFav
        ? [SCUIHelpers heartImageFilled:YES size:26.0f color:[SCUIHelpers soundCloudOrange]]
        : [SCUIHelpers heartImageFilled:NO size:26.0f color:[UIColor colorWithWhite:0.75f alpha:1.0f]];
    [self.favoriteButton setImage:img forState:UIControlStateNormal];
}

- (void)refreshPlaybackState {
    SCAudioPlayer *player = [SCAudioPlayer sharedPlayer];

    BOOL busy = (player.state == SCPlayerStateLoading || player.state == SCPlayerStateBuffering);
    if (busy) {
        [self.playPauseButton setImage:nil forState:UIControlStateNormal];
        [self.loadingSpinner startAnimating];
    } else {
        [self.loadingSpinner stopAnimating];
        UIImage *icon = (player.state == SCPlayerStatePlaying)
            ? [SCUIHelpers pauseIconWithSize:26.0f color:[UIColor whiteColor]]
            : [SCUIHelpers playIconWithSize:26.0f color:[UIColor whiteColor]];
        [self.playPauseButton setImage:icon forState:UIControlStateNormal];
    }

    // Repeat button icon
    UIColor *inactive = [UIColor colorWithWhite:0.55f alpha:1.0f];
    UIColor *active = [SCUIHelpers soundCloudOrange];
    if (player.repeatMode == SCRepeatModeOff) {
        [self.repeatButton setImage:[SCUIHelpers repeatIconWithSize:22.0f color:inactive badgeOne:NO] forState:UIControlStateNormal];
    } else if (player.repeatMode == SCRepeatModeAll) {
        [self.repeatButton setImage:[SCUIHelpers repeatIconWithSize:22.0f color:active badgeOne:NO] forState:UIControlStateNormal];
    } else {
        [self.repeatButton setImage:[SCUIHelpers repeatIconWithSize:22.0f color:active badgeOne:YES] forState:UIControlStateNormal];
    }

    // Shuffle button icon
    [self.shuffleButton setImage:[SCUIHelpers shuffleIconWithSize:22.0f color:(player.shuffleEnabled ? active : inactive)]
                        forState:UIControlStateNormal];

    // Status line
    if (player.state == SCPlayerStateLoading) {
        self.statusLabel.text = @"Đang tải luồng...";
    } else if (player.state == SCPlayerStateBuffering) {
        self.statusLabel.text = @"Đang đệm nhạc...";
    } else if (player.state == SCPlayerStateError) {
        self.statusLabel.text = @"Lỗi phát (chạm ▶ thử lại)";
    } else if (player.sleepTimerRemaining > 0) {
        self.statusLabel.text = [NSString stringWithFormat:@"Hẹn tắt: %@", [SCTrack formatTime:player.sleepTimerRemaining]];
    } else {
        self.statusLabel.text = @"";
    }
}

- (void)refreshTime {
    if (self.isDraggingSlider) return;
    SCAudioPlayer *player = [SCAudioPlayer sharedPlayer];
    NSTimeInterval dur = player.duration;
    NSTimeInterval cur = player.currentTime;

    self.elapsedLabel.text = [SCTrack formatTime:cur];
    if (dur > 0) {
        self.remainingLabel.text = [NSString stringWithFormat:@"-%@", [SCTrack formatTime:MAX(0, dur - cur)]];
        self.progressSlider.maximumValue = (float)dur;
        self.progressSlider.value = (float)MIN(dur, cur);
    } else {
        self.remainingLabel.text = @"0:00";
        self.progressSlider.maximumValue = 1.0f;
        self.progressSlider.value = 0.0f;
    }

    if (player.state == SCPlayerStatePlaying || player.state == SCPlayerStatePaused) {
        if (player.sleepTimerRemaining > 0) {
            self.statusLabel.text = [NSString stringWithFormat:@"Hẹn tắt: %@", [SCTrack formatTime:player.sleepTimerRemaining]];
        } else if ([self.statusLabel.text hasPrefix:@"Hẹn tắt:"]) {
            self.statusLabel.text = @"";
        }
    }
}

- (void)handlePlayerError:(NSNotification *)note {
    NSString *msg = note.userInfo[@"message"] ?: @"Không thể phát bài hát này.";
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Lỗi phát nhạc"
                                                    message:msg
                                                   delegate:nil
                                          cancelButtonTitle:@"Đóng"
                                          otherButtonTitles:nil];
    [alert show];
}

#pragma mark - Actions

- (void)closeTapped:(id)sender {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)queueTapped:(id)sender {
    SCQueueViewController *queueVC = [[SCQueueViewController alloc] initWithStyle:UITableViewStylePlain];
    [self.navigationController pushViewController:queueVC animated:YES];
}

- (void)sleepTimerTapped:(id)sender {
    NSTimeInterval rem = [SCAudioPlayer sharedPlayer].sleepTimerRemaining;
    NSString *title = (rem > 0)
        ? [NSString stringWithFormat:@"Hẹn giờ tắt nhạc (còn %@)", [SCTrack formatTime:rem]]
        : @"Hẹn giờ tắt nhạc";

    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title
                                                       delegate:self
                                              cancelButtonTitle:@"Huỷ"
                                         destructiveButtonTitle:@"Tắt hẹn giờ"
                                              otherButtonTitles:@"15 phút", @"30 phút", @"45 phút", @"60 phút", @"Tuỳ chỉnh thời gian...", nil];
    [sheet showInView:self.view];
}

- (void)actionSheet:(UIActionSheet *)actionSheet didDismissWithButtonIndex:(NSInteger)buttonIndex {
    if (buttonIndex == actionSheet.cancelButtonIndex) return;
    if (buttonIndex == actionSheet.destructiveButtonIndex) {
        [[SCAudioPlayer sharedPlayer] setSleepTimerMinutes:0];
        return;
    }
    NSInteger minutes = 0;
    if (buttonIndex == 1) minutes = 15;
    else if (buttonIndex == 2) minutes = 30;
    else if (buttonIndex == 3) minutes = 45;
    else if (buttonIndex == 4) minutes = 60;
    else if (buttonIndex == 5) {
        [self showCustomSleepTimerAlert];
        return;
    }
    if (minutes > 0) {
        [[SCAudioPlayer sharedPlayer] setSleepTimerMinutes:minutes];
    }
}

- (void)showCustomSleepTimerAlert {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Tuỳ chỉnh hẹn giờ tắt"
                                                    message:@"Nhập số phút (VD: 5, 20, 90) hoặc dạng giờ:phút (VD: 1:30):"
                                                   delegate:self
                                          cancelButtonTitle:@"Huỷ"
                                          otherButtonTitles:@"Đặt hẹn giờ", nil];
    alert.tag = 901;
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    UITextField *tf = [alert textFieldAtIndex:0];
    tf.placeholder = @"VD: 20 hoặc 1:30";
    tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    NSTimeInterval rem = [SCAudioPlayer sharedPlayer].sleepTimerRemaining;
    if (rem > 0) {
        tf.text = [NSString stringWithFormat:@"%ld", (long)MAX(1, (NSInteger)ceil(rem / 60.0))];
    }
    [alert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (alertView.tag != 901 || buttonIndex == alertView.cancelButtonIndex) {
        return;
    }
    NSString *raw = [[alertView textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSInteger totalMinutes = 0;

    if ([raw rangeOfString:@":"].location != NSNotFound) {
        NSArray *parts = [raw componentsSeparatedByString:@":"];
        if (parts.count == 2) {
            NSInteger hours = [parts[0] integerValue];
            NSInteger mins = [parts[1] integerValue];
            if (hours >= 0 && mins >= 0 && mins < 60) {
                totalMinutes = hours * 60 + mins;
            }
        }
    } else if (raw.length > 0) {
        totalMinutes = [raw integerValue];
    }

    if (totalMinutes < 1 || totalMinutes > 1440) {
        UIAlertView *err = [[UIAlertView alloc] initWithTitle:@"Thời gian không hợp lệ"
                                                      message:@"Vui lòng nhập từ 1 đến 1440 phút (hoặc dạng giờ:phút như 1:30)."
                                                     delegate:nil
                                            cancelButtonTitle:@"Đóng"
                                            otherButtonTitles:nil];
        [err show];
        return;
    }

    [[SCAudioPlayer sharedPlayer] setSleepTimerMinutes:totalMinutes];
}

- (void)favoriteTapped:(id)sender {
    SCTrack *track = [SCAudioPlayer sharedPlayer].currentTrack;
    if (!track) return;
    BOOL nowFav = [[SCFavoritesManager sharedManager] toggleFavoriteTrack:track];
    [self refreshFavoriteButton];

    // Quick pulse animation for tactile feedback
    [UIView animateWithDuration:0.12 animations:^{
        self.favoriteButton.transform = CGAffineTransformMakeScale(1.25f, 1.25f);
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.12 animations:^{
            self.favoriteButton.transform = CGAffineTransformIdentity;
        }];
    }];

    self.statusLabel.text = nowFav ? @"Đã thêm vào Yêu thích" : @"Đã bỏ khỏi Yêu thích";
}

- (void)playPauseTapped:(id)sender {
    [[SCAudioPlayer sharedPlayer] togglePlayPause];
}

- (void)nextTapped:(id)sender {
    [[SCAudioPlayer sharedPlayer] nextTrack];
}

- (void)prevTapped:(id)sender {
    [[SCAudioPlayer sharedPlayer] previousTrack];
}

- (void)repeatTapped:(id)sender {
    SCRepeatMode mode = [[SCAudioPlayer sharedPlayer] cycleRepeatMode];
    if (mode == SCRepeatModeOff) self.statusLabel.text = @"Lặp lại: Tắt";
    else if (mode == SCRepeatModeAll) self.statusLabel.text = @"Lặp lại: Danh sách";
    else self.statusLabel.text = @"Lặp lại: 1 bài";
}

- (void)shuffleTapped:(id)sender {
    BOOL on = [[SCAudioPlayer sharedPlayer] toggleShuffle];
    self.statusLabel.text = on ? @"Phát ngẫu nhiên: Bật" : @"Phát ngẫu nhiên: Tắt";
}

#pragma mark - Scrubber

- (void)sliderTouchDown:(UISlider *)slider {
    self.isDraggingSlider = YES;
}

- (void)sliderValueChanged:(UISlider *)slider {
    self.elapsedLabel.text = [SCTrack formatTime:slider.value];
    NSTimeInterval dur = [SCAudioPlayer sharedPlayer].duration;
    if (dur > 0) {
        self.remainingLabel.text = [NSString stringWithFormat:@"-%@", [SCTrack formatTime:MAX(0, dur - slider.value)]];
    }
}

- (void)sliderTouchUp:(UISlider *)slider {
    self.isDraggingSlider = NO;
    [[SCAudioPlayer sharedPlayer] seekToTime:slider.value];
}

@end
