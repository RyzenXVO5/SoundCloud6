//
//  SCTrackCell.h
//  SoundCloud6
//
//  Custom UITableViewCell displaying track thumbnail, title, artist,
//  duration, playing indicator, and one-tap Favorite heart button.
//

#import <UIKit/UIKit.h>
#import "SCTrack.h"

@class SCTrackCell;

@protocol SCTrackCellDelegate <NSObject>
@optional
- (void)trackCellDidToggleFavorite:(SCTrackCell *)cell track:(SCTrack *)track;
@end

@interface SCTrackCell : UITableViewCell

@property (nonatomic, weak) id<SCTrackCellDelegate> delegate;
@property (nonatomic, strong, readonly) SCTrack *track;

- (void)configureWithTrack:(SCTrack *)track
                 isPlaying:(BOOL)isPlaying
                isFavorite:(BOOL)isFavorite;

@end
