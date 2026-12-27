//
//  SCSearchViewController.m
//  SoundCloud6
//

#import "SCSearchViewController.h"
#import "SCAPIClient.h"
#import "SCAudioPlayer.h"
#import "SCFavoritesManager.h"
#import "SCTrackCell.h"
#import "SCURLFetcher.h"
#import "SCUIHelpers.h"

@interface SCSearchViewController () <UISearchBarDelegate, SCTrackCellDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) NSArray *searchResults;
@property (nonatomic, strong) NSArray *featuredTracks;
@property (nonatomic, assign) BOOL showingSearchResults;
@property (nonatomic, assign) BOOL isLoading;
@property (nonatomic, copy) NSString *statusMessage;
@property (nonatomic, strong) SCURLFetcher *activeRequest;
@property (nonatomic, strong) UIActivityIndicatorView *navSpinner;
@end

@implementation SCSearchViewController

- (id)init {
    self = [super init];
    if (self) {
        self.title = @"Khám phá";
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Tìm nhạc"
                                                        image:[SCUIHelpers tabIconSearch]
                                                          tag:0];
        _searchResults = @[];
        _featuredTracks = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 62.0f;

    // Search bar header + quick genre bar
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 82.0f)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    header.backgroundColor = [UIColor colorWithWhite:0.95f alpha:1.0f];

    _searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, header.bounds.size.width, 44.0f)];
    _searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _searchBar.placeholder = @"Tìm bài hát, nghệ sĩ hoặc dán link...";
    _searchBar.delegate = self;
    _searchBar.tintColor = [SCUIHelpers darkBarColor];
    [header addSubview:_searchBar];

    UIScrollView *chipScroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 44.0f, header.bounds.size.width, 38.0f)];
    chipScroll.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    chipScroll.showsHorizontalScrollIndicator = NO;
    chipScroll.backgroundColor = [UIColor colorWithWhite:0.93f alpha:1.0f];

    NSArray *quickQueries = @[@"Lofi Chill", @"V-Pop", @"Acoustic", @"EDM", @"Piano", @"Rap Việt", @"Jazz"];
    CGFloat x = 8.0f;
    for (NSUInteger i = 0; i < quickQueries.count; i++) {
        NSString *title = quickQueries[i];
        UIFont *font = [UIFont boldSystemFontOfSize:12.0f];
        CGSize sz = [title sizeWithFont:font];
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeRoundedRect];
        btn.frame = CGRectMake(x, 5.0f, sz.width + 20.0f, 28.0f);
        btn.titleLabel.font = font;
        [btn setTitle:title forState:UIControlStateNormal];
        [btn setTitleColor:[SCUIHelpers darkBarColor] forState:UIControlStateNormal];
        btn.tag = (NSInteger)i;
        [btn addTarget:self action:@selector(quickChipTapped:) forControlEvents:UIControlEventTouchUpInside];
        [chipScroll addSubview:btn];
        x += btn.frame.size.width + 6.0f;
    }
    chipScroll.contentSize = CGSizeMake(x + 4.0f, 38.0f);
    [header addSubview:chipScroll];

    self.tableView.tableHeaderView = header;

    // Left bar button: Paste SoundCloud Link
    UIBarButtonItem *linkBtn = [[UIBarButtonItem alloc] initWithTitle:@"Dán Link"
                                                                style:UIBarButtonItemStyleBordered
                                                               target:self
                                                               action:@selector(pasteLinkTapped:)];
    self.navigationItem.leftBarButtonItem = linkBtn;

    // Right bar button: Refresh / Spinner
    _navSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _navSpinner.hidesWhenStopped = YES;
    [self updateRightNavButton];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(reloadTable) name:SCAudioPlayerTrackDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(reloadTable) name:SCFavoritesDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(reloadTable) name:SCHistoryDidChangeNotification object:nil];

    [self loadFeaturedTracks];
}

- (void)dealloc {
    [self.activeRequest cancel];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadTable {
    [self.tableView reloadData];
}

- (void)updateRightNavButton {
    if (self.isLoading) {
        [self.navSpinner startAnimating];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.navSpinner];
    } else {
        [self.navSpinner stopAnimating];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                                                               target:self
                                                                                               action:@selector(refreshTapped:)];
    }
}

#pragma mark - Networking

- (void)loadFeaturedTracks {
    [self.activeRequest cancel];
    self.isLoading = YES;
    self.statusMessage = @"Đang tải danh sách thịnh hành...";
    [self updateRightNavButton];
    [self.tableView reloadData];

    __weak typeof(self) weakSelf = self;
    self.activeRequest = [[SCAPIClient sharedClient] fetchFeaturedTracksWithCompletion:^(NSArray *tracks, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.isLoading = NO;
        [strongSelf updateRightNavButton];

        if (error) {
            strongSelf.statusMessage = error.localizedDescription;
        } else {
            strongSelf.featuredTracks = tracks ?: @[];
            strongSelf.statusMessage = (tracks.count == 0) ? @"Không có bài hát gợi ý." : nil;
        }
        [strongSelf.tableView reloadData];
    }];
}

- (void)performSearchForText:(NSString *)text {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        self.showingSearchResults = NO;
        [self.tableView reloadData];
        return;
    }

    [self.activeRequest cancel];
    self.showingSearchResults = YES;
    self.isLoading = YES;
    self.statusMessage = @"Đang tìm kiếm trên SoundCloud...";
    [self updateRightNavButton];
    [self.tableView reloadData];

    BOOL isURL = ([trimmed rangeOfString:@"soundcloud.com" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                  [trimmed rangeOfString:@"on.soundcloud.com" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                  [trimmed rangeOfString:@"snd.sc" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                  [trimmed rangeOfString:@"http://" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                  [trimmed rangeOfString:@"https://" options:NSCaseInsensitiveSearch].location != NSNotFound);

    __weak typeof(self) weakSelf = self;
    SCTracksCompletion handler = ^(NSArray *tracks, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.isLoading = NO;
        [strongSelf updateRightNavButton];

        if (error) {
            strongSelf.searchResults = @[];
            strongSelf.statusMessage = error.localizedDescription;
        } else {
            strongSelf.searchResults = tracks ?: @[];
            strongSelf.statusMessage = (tracks.count == 0) ? @"Không tìm thấy bài hát phù hợp." : nil;
        }
        [strongSelf.tableView reloadData];
    };

    if (isURL) {
        self.activeRequest = [[SCAPIClient sharedClient] resolveSoundCloudURL:trimmed completion:handler];
    } else {
        self.activeRequest = [[SCAPIClient sharedClient] searchTracksWithQuery:trimmed limit:25 completion:handler];
    }
}

#pragma mark - Actions

- (void)refreshTapped:(id)sender {
    if (self.showingSearchResults && self.searchBar.text.length > 0) {
        [self performSearchForText:self.searchBar.text];
    } else {
        [self loadFeaturedTracks];
    }
}

- (void)quickChipTapped:(UIButton *)sender {
    NSString *query = [sender titleForState:UIControlStateNormal];
    self.searchBar.text = query;
    [self.searchBar resignFirstResponder];
    [self performSearchForText:query];
}

- (void)pasteLinkTapped:(id)sender {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Mở link SoundCloud"
                                                    message:@"Dán đường dẫn bài hát hoặc playlist SoundCloud:"
                                                   delegate:self
                                          cancelButtonTitle:@"Huỷ"
                                          otherButtonTitles:@"Tìm & Mở", nil];
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    UITextField *tf = [alert textFieldAtIndex:0];
    tf.placeholder = @"https://soundcloud.com/...";
    tf.keyboardType = UIKeyboardTypeURL;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;

    NSString *paste = [UIPasteboard generalPasteboard].string;
    if (paste && [paste rangeOfString:@"soundcloud" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        tf.text = paste;
    }
    [alert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex != alertView.cancelButtonIndex) {
        NSString *urlText = [alertView textFieldAtIndex:0].text;
        if (urlText.length > 0) {
            self.searchBar.text = urlText;
            [self performSearchForText:urlText];
        }
    }
}

#pragma mark - UISearchBarDelegate

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    [self performSearchForText:searchBar.text];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    if (searchText.length == 0) {
        self.showingSearchResults = NO;
        self.searchResults = @[];
        self.statusMessage = nil;
        [self.tableView reloadData];
    }
}

- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [self.searchBar resignFirstResponder];
}

#pragma mark - UITableViewDataSource & Delegate

- (NSArray *)tracksForSection:(NSInteger)section {
    if (self.showingSearchResults) {
        return self.searchResults;
    }
    NSArray *history = [[SCFavoritesManager sharedManager] recentHistory];
    if (history.count > 0 && section == 0) {
        return history;
    }
    return self.featuredTracks;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (self.showingSearchResults) {
        return 1;
    }
    NSArray *history = [[SCFavoritesManager sharedManager] recentHistory];
    return (history.count > 0) ? 2 : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.showingSearchResults) {
        return [NSString stringWithFormat:@"Kết quả tìm kiếm (%lu)", (unsigned long)self.searchResults.count];
    }
    NSArray *history = [[SCFavoritesManager sharedManager] recentHistory];
    if (history.count > 0 && section == 0) {
        return @"Nghe gần đây";
    }
    return @"Thịnh hành trên SoundCloud";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSArray *tracks = [self tracksForSection:section];
    if (tracks.count == 0 && self.statusMessage.length > 0) {
        return 1; // Status/error row
    }
    return (NSInteger)tracks.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *tracks = [self tracksForSection:indexPath.section];
    if (tracks.count == 0) {
        static NSString *msgCellID = @"SCStatusCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:msgCellID];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:msgCellID];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.font = [UIFont systemFontOfSize:13.0f];
            cell.textLabel.textColor = [UIColor colorWithWhite:0.45f alpha:1.0f];
            cell.textLabel.numberOfLines = 3;
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
        }
        cell.textLabel.text = self.statusMessage ?: @"";
        return cell;
    }

    static NSString *cellID = @"SCSearchTrackCell";
    SCTrackCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[SCTrackCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cellID];
        cell.delegate = self;
    }

    SCTrack *track = tracks[(NSUInteger)indexPath.row];
    SCTrack *current = [SCAudioPlayer sharedPlayer].currentTrack;
    BOOL isPlaying = (current && [current isEqualToTrack:track]);
    BOOL isFav = [[SCFavoritesManager sharedManager] isFavoriteTrack:track];
    [cell configureWithTrack:track isPlaying:isPlaying isFavorite:isFav];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.searchBar resignFirstResponder];

    NSArray *tracks = [self tracksForSection:indexPath.section];
    if (indexPath.row >= (NSInteger)tracks.count) return;

    SCTrack *selected = tracks[(NSUInteger)indexPath.row];
    [[SCAudioPlayer sharedPlayer] playTrack:selected inQueue:tracks];
    [self presentNowPlayingViewController];
}

- (void)trackCellDidToggleFavorite:(SCTrackCell *)cell track:(SCTrack *)track {
    [[SCFavoritesManager sharedManager] toggleFavoriteTrack:track];
    [self.tableView reloadData];
}

@end
