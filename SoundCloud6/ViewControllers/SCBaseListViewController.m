//
//  SCBaseListViewController.m
//  SoundCloud6
//

#import "SCBaseListViewController.h"
#import "SCAudioPlayer.h"
#import "SCNowPlayingViewController.h"
#import "SCUIHelpers.h"

static const CGFloat kMiniPlayerHeight = 52.0f;

@interface SCBaseListViewController ()
@property (nonatomic, strong, readwrite) UITableView *tableView;
@property (nonatomic, strong, readwrite) SCMiniPlayerBar *miniPlayerBar;
@end

@implementation SCBaseListViewController

- (UITableViewStyle)preferredTableViewStyle {
    return UITableViewStylePlain;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor whiteColor];

    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:[self preferredTableViewStyle]];
    _tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    [self.view addSubview:_tableView];

    CGRect miniFrame = CGRectMake(0, self.view.bounds.size.height - kMiniPlayerHeight, self.view.bounds.size.width, kMiniPlayerHeight);
    _miniPlayerBar = [[SCMiniPlayerBar alloc] initWithFrame:miniFrame];
    _miniPlayerBar.delegate = self;
    [self.view addSubview:_miniPlayerBar];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playerTrackOrStateChanged:)
                                                 name:SCAudioPlayerTrackDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playerTrackOrStateChanged:)
                                                 name:SCAudioPlayerStateDidChangeNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.miniPlayerBar refreshState];
    [self updateMiniPlayerLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateMiniPlayerLayout];
}

- (void)playerTrackOrStateChanged:(NSNotification *)note {
    [self updateMiniPlayerLayout];
}

- (void)updateMiniPlayerLayout {
    BOOL hasTrack = ([SCAudioPlayer sharedPlayer].currentTrack != nil);
    self.miniPlayerBar.hidden = !hasTrack;

    CGFloat bottomInset = hasTrack ? kMiniPlayerHeight : 0.0f;
    CGRect b = self.view.bounds;
    self.miniPlayerBar.frame = CGRectMake(0, b.size.height - kMiniPlayerHeight, b.size.width, kMiniPlayerHeight);

    UIEdgeInsets insets = self.tableView.contentInset;
    insets.bottom = bottomInset;
    self.tableView.contentInset = insets;

    UIEdgeInsets scrollInsets = self.tableView.scrollIndicatorInsets;
    scrollInsets.bottom = bottomInset;
    self.tableView.scrollIndicatorInsets = scrollInsets;
}

- (void)miniPlayerBarDidTapOpenPlayer:(id)sender {
    [self presentNowPlayingViewController];
}

- (void)presentNowPlayingViewController {
    SCNowPlayingViewController *playerVC = [[SCNowPlayingViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:playerVC];
    nav.navigationBar.tintColor = [SCUIHelpers darkBarColor];
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - UITableViewDataSource stubs

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Empty"];
}

@end
