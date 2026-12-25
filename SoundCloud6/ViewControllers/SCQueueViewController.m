//
//  SCQueueViewController.m
//  SoundCloud6
//

#import "SCQueueViewController.h"
#import "SCAudioPlayer.h"
#import "SCFavoritesManager.h"
#import "SCTrackCell.h"

@interface SCQueueViewController () <SCTrackCellDelegate>
@end

@implementation SCQueueViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Hàng đợi phát";
    self.tableView.rowHeight = 62.0f;

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(reloadData) name:SCAudioPlayerTrackDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(reloadData) name:SCAudioPlayerQueueDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(reloadData) name:SCFavoritesDidChangeNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadData {
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[SCAudioPlayer sharedPlayer].queue.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellID = @"SCQueueTrackCell";
    SCTrackCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[SCTrackCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cellID];
        cell.delegate = self;
    }
    SCAudioPlayer *player = [SCAudioPlayer sharedPlayer];
    SCTrack *track = player.queue[(NSUInteger)indexPath.row];
    BOOL isPlaying = (indexPath.row == player.currentIndex);
    BOOL isFav = [[SCFavoritesManager sharedManager] isFavoriteTrack:track];
    [cell configureWithTrack:track isPlaying:isPlaying isFavorite:isFav];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [[SCAudioPlayer sharedPlayer] playQueueAtIndex:indexPath.row];
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)trackCellDidToggleFavorite:(SCTrackCell *)cell track:(SCTrack *)track {
    [[SCFavoritesManager sharedManager] toggleFavoriteTrack:track];
    [self.tableView reloadData];
}

@end
