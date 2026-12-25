//
//  SCBaseListViewController.h
//  SoundCloud6
//
//  Base view controller providing a UITableView + docked SCMiniPlayerBar
//  and clean modal presentation of SCNowPlayingViewController.
//

#import <UIKit/UIKit.h>
#import "SCMiniPlayerBar.h"

@interface SCBaseListViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, SCMiniPlayerBarDelegate>

@property (nonatomic, strong, readonly) UITableView *tableView;
@property (nonatomic, strong, readonly) SCMiniPlayerBar *miniPlayerBar;

- (UITableViewStyle)preferredTableViewStyle;
- (void)presentNowPlayingViewController;
- (void)updateMiniPlayerLayout;

@end
