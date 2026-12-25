//
//  SCFavoritesViewController.m
//  SoundCloud6
//

#import "SCFavoritesViewController.h"
#import <stdlib.h>
#import "SCFavoritesManager.h"
#import "SCAudioPlayer.h"
#import "SCTrackCell.h"
#import "SCUIHelpers.h"

@interface SCFavoritesViewController () <UISearchBarDelegate, SCTrackCellDelegate>
@property (nonatomic, strong) UISearchBar *filterBar;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) NSArray *displayedFavorites;
@property (nonatomic, copy) NSString *filterQuery;
@end

@implementation SCFavoritesViewController

- (id)init {
    self = [super init];
    if (self) {
        self.title = @"Yêu thích";
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Yêu thích"
                                                        image:[SCUIHelpers tabIconFavorites]
                                                          tag:1];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 62.0f;

    self.navigationItem.rightBarButtonItem = self.editButtonItem;

    // Header with Filter SearchBar + Play All / Shuffle All buttons
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 86.0f)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    header.backgroundColor = [UIColor colorWithWhite:0.95f alpha:1.0f];

    _filterBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, header.bounds.size.width, 44.0f)];
    _filterBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _filterBar.placeholder = @"Lọc trong danh sách yêu thích...";
    _filterBar.delegate = self;
    _filterBar.tintColor = [SCUIHelpers darkBarColor];
    [header addSubview:_filterBar];

    CGFloat btnW = (header.bounds.size.width - 30.0f) * 0.5f;
    UIButton *playAllBtn = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    playAllBtn.frame = CGRectMake(10.0f, 50.0f, btnW, 30.0f);
    playAllBtn.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleRightMargin;
    playAllBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0f];
    [playAllBtn setTitle:@"▶ Phát tất cả" forState:UIControlStateNormal];
    [playAllBtn setTitleColor:[SCUIHelpers soundCloudOrange] forState:UIControlStateNormal];
    [playAllBtn addTarget:self action:@selector(playAllTapped:) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:playAllBtn];

    UIButton *shuffleAllBtn = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    shuffleAllBtn.frame = CGRectMake(20.0f + btnW, 50.0f, btnW, 30.0f);
    shuffleAllBtn.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleLeftMargin;
    shuffleAllBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0f];
    [shuffleAllBtn setTitle:@"Trộn phát" forState:UIControlStateNormal];
    [shuffleAllBtn setTitleColor:[SCUIHelpers darkBarColor] forState:UIControlStateNormal];
    [shuffleAllBtn addTarget:self action:@selector(shuffleAllTapped:) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:shuffleAllBtn];

    self.tableView.tableHeaderView = header;

    _emptyLabel = [[UILabel alloc] initWithFrame:CGRectMake(24, 140, self.view.bounds.size.width - 48, 80)];
    _emptyLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _emptyLabel.numberOfLines = 4;
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.font = [UIFont systemFontOfSize:14.0f];
    _emptyLabel.textColor = [UIColor colorWithWhite:0.50f alpha:1.0f];
    _emptyLabel.backgroundColor = [UIColor clearColor];
    _emptyLabel.text = @"Chưa có bài hát yêu thích nào.\nHãy bấm biểu tượng trái tim trên bài hát để lưu lại cho lần nghe sau!";
    [self.tableView addSubview:_emptyLabel];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(reloadFavorites) name:SCFavoritesDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(reloadFavorites) name:SCAudioPlayerTrackDidChangeNotification object:nil];

    [self reloadFavorites];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    [super setEditing:editing animated:animated];
    [self.tableView setEditing:editing animated:animated];
}

- (void)reloadFavorites {
    NSArray *all = [[SCFavoritesManager sharedManager] favorites];
    if (self.filterQuery.length > 0) {
        NSMutableArray *filtered = [NSMutableArray array];
        for (SCTrack *t in all) {
            BOOL matchTitle = (t.title && [t.title rangeOfString:self.filterQuery options:NSCaseInsensitiveSearch].location != NSNotFound);
            BOOL matchArtist = (t.artist && [t.artist rangeOfString:self.filterQuery options:NSCaseInsensitiveSearch].location != NSNotFound);
            if (matchTitle || matchArtist) {
                [filtered addObject:t];
            }
        }
        self.displayedFavorites = filtered;
    } else {
        self.displayedFavorites = all;
    }

    self.emptyLabel.hidden = (all.count > 0);
    self.navigationItem.title = all.count > 0 ? [NSString stringWithFormat:@"Yêu thích (%lu)", (unsigned long)all.count] : @"Yêu thích";
    [self.tableView reloadData];
}

#pragma mark - Actions

- (void)playAllTapped:(id)sender {
    if (self.displayedFavorites.count == 0) return;
    [SCAudioPlayer sharedPlayer].shuffleEnabled = NO;
    [[SCAudioPlayer sharedPlayer] playTrack:self.displayedFavorites[0] inQueue:self.displayedFavorites];
    [self presentNowPlayingViewController];
}

- (void)shuffleAllTapped:(id)sender {
    if (self.displayedFavorites.count == 0) return;
    [SCAudioPlayer sharedPlayer].shuffleEnabled = YES;
    NSUInteger randomIdx = (NSUInteger)arc4random_uniform((u_int32_t)self.displayedFavorites.count);
    [[SCAudioPlayer sharedPlayer] playTrack:self.displayedFavorites[randomIdx] inQueue:self.displayedFavorites];
    [self presentNowPlayingViewController];
}

#pragma mark - UISearchBarDelegate

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    self.filterQuery = [searchText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [self reloadFavorites];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [self.filterBar resignFirstResponder];
}

#pragma mark - UITableViewDataSource & Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.displayedFavorites.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellID = @"SCFavoriteTrackCell";
    SCTrackCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[SCTrackCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cellID];
        cell.delegate = self;
    }

    SCTrack *track = self.displayedFavorites[(NSUInteger)indexPath.row];
    SCTrack *current = [SCAudioPlayer sharedPlayer].currentTrack;
    BOOL isPlaying = (current && [current isEqualToTrack:track]);
    [cell configureWithTrack:track isPlaying:isPlaying isFavorite:YES];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.filterBar resignFirstResponder];
    if (indexPath.row >= (NSInteger)self.displayedFavorites.count) return;

    SCTrack *selected = self.displayedFavorites[(NSUInteger)indexPath.row];
    [[SCAudioPlayer sharedPlayer] playTrack:selected inQueue:self.displayedFavorites];
    [self presentNowPlayingViewController];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete) {
        SCTrack *track = self.displayedFavorites[(NSUInteger)indexPath.row];
        [[SCFavoritesManager sharedManager] removeFavoriteTrack:track];
    }
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    // Allow reordering when not filtering
    return (self.filterQuery.length == 0);
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath toIndexPath:(NSIndexPath *)destinationIndexPath {
    if (self.filterQuery.length == 0) {
        [[SCFavoritesManager sharedManager] moveFavoriteFromIndex:(NSUInteger)sourceIndexPath.row
                                                          toIndex:(NSUInteger)destinationIndexPath.row];
    }
}

- (void)trackCellDidToggleFavorite:(SCTrackCell *)cell track:(SCTrack *)track {
    [[SCFavoritesManager sharedManager] removeFavoriteTrack:track];
}

@end
