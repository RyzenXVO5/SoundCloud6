//
//  SCAppDelegate.m
//  SoundCloud6
//

#import "SCAppDelegate.h"
#import "SCSearchViewController.h"
#import "SCFavoritesViewController.h"
#import "SCSettingsViewController.h"
#import "SCAudioPlayer.h"
#import "SCUIHelpers.h"

@interface SCRootTabBarController : UITabBarController
@end

@implementation SCRootTabBarController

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

// Portrait lock for clean iPhone 4s 320x480 ergonomics (iOS 6 API)
- (BOOL)shouldAutorotate {
    return NO;
}

#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 90000
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
#else
- (NSUInteger)supportedInterfaceOrientations {
#endif
    return UIInterfaceOrientationMaskPortrait;
}

@end

@implementation SCAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [application setStatusBarStyle:UIStatusBarStyleBlackOpaque animated:NO];

    // Configure global iOS 6 bar appearance
    [[UINavigationBar appearance] setTintColor:[SCUIHelpers darkBarColor]];
    [[UITabBar appearance] setTintColor:[SCUIHelpers darkBarColor]];
    [[UITabBar appearance] setSelectedImageTintColor:[SCUIHelpers soundCloudOrange]];

    // Prepare background audio & remote control events
    [[SCAudioPlayer sharedPlayer] configureAudioSession];

    SCSearchViewController *searchVC = [[SCSearchViewController alloc] init];
    UINavigationController *searchNav = [[UINavigationController alloc] initWithRootViewController:searchVC];

    SCFavoritesViewController *favVC = [[SCFavoritesViewController alloc] init];
    UINavigationController *favNav = [[UINavigationController alloc] initWithRootViewController:favVC];

    SCSettingsViewController *settingsVC = [[SCSettingsViewController alloc] init];
    UINavigationController *settingsNav = [[UINavigationController alloc] initWithRootViewController:settingsVC];

    SCRootTabBarController *tabController = [[SCRootTabBarController alloc] init];
    tabController.viewControllers = @[searchNav, favNav, settingsNav];
    self.tabBarController = tabController;

    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    self.window.backgroundColor = [SCUIHelpers darkBarColor];
    self.window.rootViewController = self.tabBarController;
    [self.window makeKeyAndVisible];

    [tabController becomeFirstResponder];
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    // Keep remote control events active while backgrounded on iOS 6.1.3
    [application beginReceivingRemoteControlEvents];
}

- (void)applicationWillTerminate:(UIApplication *)application {
    [application endReceivingRemoteControlEvents];
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    [[SCAudioPlayer sharedPlayer] handleRemoteControlEvent:event];
}

@end
