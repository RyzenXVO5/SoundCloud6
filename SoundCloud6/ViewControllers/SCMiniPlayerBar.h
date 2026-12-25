//
//  SCMiniPlayerBar.h
//  SoundCloud6
//
//  Compact docked Now Playing bar above the TabBar.
//

#import <UIKit/UIKit.h>

@protocol SCMiniPlayerBarDelegate <NSObject>
- (void)miniPlayerBarDidTapOpenPlayer:(id)sender;
@end

@interface SCMiniPlayerBar : UIView

@property (nonatomic, weak) id<SCMiniPlayerBarDelegate> delegate;

- (void)refreshState;

@end
