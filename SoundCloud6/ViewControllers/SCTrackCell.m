//
//  SCTrackCell.m
//  SoundCloud6
//

#import "SCTrackCell.h"
#import <QuartzCore/QuartzCore.h>
#import "SCImageLoader.h"
#import "SCURLFetcher.h"
#import "SCUIHelpers.h"

@interface SCTrackCell ()
@property (nonatomic, strong, readwrite) SCTrack *track;
@property (nonatomic, strong) UIImageView *thumbView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) UIButton *favButton;
@property (nonatomic, strong) SCURLFetcher *imageFetcher;
@end

@implementation SCTrackCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleGray;

        _thumbView = [[UIImageView alloc] initWithFrame:CGRectMake(10, 7, 48, 48)];
        _thumbView.contentMode = UIViewContentModeScaleAspectFill;
        _thumbView.clipsToBounds = YES;
        _thumbView.layer.cornerRadius = 5.0f;
        _thumbView.layer.borderColor = [UIColor colorWithWhite:0.0f alpha:0.15f].CGColor;
        _thumbView.layer.borderWidth = 1.0f;
        _thumbView.backgroundColor = [UIColor colorWithWhite:0.90f alpha:1.0f];
        [self.contentView addSubview:_thumbView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(68, 9, 198, 20)];
        _titleLabel.font = [UIFont boldSystemFontOfSize:14.0f];
        _titleLabel.textColor = [UIColor colorWithWhite:0.12f alpha:1.0f];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self.contentView addSubview:_titleLabel];

        _artistLabel = [[UILabel alloc] initWithFrame:CGRectMake(68, 32, 152, 18)];
        _artistLabel.font = [UIFont systemFontOfSize:12.0f];
        _artistLabel.textColor = [UIColor colorWithWhite:0.45f alpha:1.0f];
        _artistLabel.backgroundColor = [UIColor clearColor];
        _artistLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self.contentView addSubview:_artistLabel];

        _durationLabel = [[UILabel alloc] initWithFrame:CGRectMake(222, 32, 46, 18)];
        _durationLabel.font = [UIFont systemFontOfSize:11.0f];
        _durationLabel.textColor = [UIColor colorWithWhite:0.55f alpha:1.0f];
        _durationLabel.textAlignment = NSTextAlignmentRight;
        _durationLabel.backgroundColor = [UIColor clearColor];
        _durationLabel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [self.contentView addSubview:_durationLabel];

        _favButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _favButton.frame = CGRectMake(272, 9, 42, 44);
        _favButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [_favButton addTarget:self action:@selector(favoriteTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_favButton];
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [self.imageFetcher cancel];
    self.imageFetcher = nil;
    self.track = nil;
    self.thumbView.image = [[SCImageLoader sharedLoader] placeholderArtwork];
}

- (void)dealloc {
    [self.imageFetcher cancel];
}

- (void)configureWithTrack:(SCTrack *)track
                 isPlaying:(BOOL)isPlaying
                isFavorite:(BOOL)isFavorite {
    [self.imageFetcher cancel];
    self.imageFetcher = nil;
    self.track = track;

    if (isPlaying) {
        self.titleLabel.text = [NSString stringWithFormat:@"▶ %@", track.title ?: @""];
        self.titleLabel.textColor = [SCUIHelpers soundCloudOrange];
    } else {
        self.titleLabel.text = track.title ?: @"Không có tiêu đề";
        self.titleLabel.textColor = [UIColor colorWithWhite:0.12f alpha:1.0f];
    }

    self.artistLabel.text = track.artist ?: @"SoundCloud";
    self.durationLabel.text = [track formattedDuration];

    UIImage *heartImg = isFavorite
        ? [SCUIHelpers heartImageFilled:YES size:20.0f color:[SCUIHelpers soundCloudOrange]]
        : [SCUIHelpers heartImageFilled:NO size:20.0f color:[UIColor colorWithWhite:0.62f alpha:1.0f]];
    [self.favButton setImage:heartImg forState:UIControlStateNormal];

    UIImage *cached = [[SCImageLoader sharedLoader] cachedImageForTrack:track large:NO];
    if (cached) {
        self.thumbView.image = cached;
    } else {
        self.thumbView.image = [[SCImageLoader sharedLoader] placeholderArtwork];
        NSString *expectedTrackId = [track.trackId copy];
        __weak typeof(self) weakSelf = self;
        self.imageFetcher = [[SCImageLoader sharedLoader] loadArtworkForTrack:track large:NO completion:^(UIImage *image, BOOL fromCache) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if ([strongSelf.track.trackId isEqualToString:expectedTrackId] && image) {
                strongSelf.thumbView.image = image;
            }
        }];
    }
}

- (void)favoriteTapped:(id)sender {
    if (self.track && [self.delegate respondsToSelector:@selector(trackCellDidToggleFavorite:track:)]) {
        [self.delegate trackCellDidToggleFavorite:self track:self.track];
    }
}

@end
