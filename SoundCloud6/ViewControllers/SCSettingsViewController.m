//
//  SCSettingsViewController.m
//  SoundCloud6
//

#import "SCSettingsViewController.h"
#import "SCConfig.h"
#import "SCAPIClient.h"
#import "SCImageLoader.h"
#import "SCFavoritesManager.h"
#import "SCUIHelpers.h"

typedef enum {
    SCSettingsAlertProxyURL = 100,
    SCSettingsAlertClientID = 101
} SCSettingsAlertTag;

@interface SCSettingsViewController () <UIAlertViewDelegate>
@property (nonatomic, assign) BOOL isTesting;
@end

@implementation SCSettingsViewController

- (id)init {
    self = [super init];
    if (self) {
        self.title = @"Cài đặt";
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Cài đặt"
                                                        image:[SCUIHelpers tabIconSettings]
                                                          tag:2];
    }
    return self;
}

- (UITableViewStyle)preferredTableViewStyle {
    return UITableViewStyleGrouped;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(reloadSettings)
                                                 name:SCConfigDidChangeNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)reloadSettings {
    [self.tableView reloadData];
}

#pragma mark - Table Sections

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 4;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"Kết nối SoundCloud (iOS 6.1.3)";
        case 1: return @"Chế độ Trực tiếp (Direct HTTPS)";
        case 2: return @"Bộ nhớ & Dữ liệu";
        case 3: return @"Thông tin ứng dụng";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"Không cần bật Proxy! Từ v1.1 ứng dụng đã tích hợp sẵn TLS 1.2 hiện đại (mbedTLS) và bộ chuyển luồng AAC ngay trên iPhone 4s để dùng độc lập mọi lúc mọi nơi. Chỉ bật Proxy nếu bạn muốn đi qua máy tính.";
    }
    if (section == 1) {
        return @"Chế độ Trực tiếp chạy hoàn toàn độc lập bằng mbedTLS (TLS 1.2 AES-GCM / ChaCha20), tự lấy client_id và tự phát nhạc SoundCloud trên mọi Wi-Fi.";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return 3; // Proxy switch, Proxy URL, Test connection
        case 1: return 3; // Custom client_id, Refresh client_id, Relaxed SSL switch
        case 2: return 2; // Clear image cache, Clear history
        case 3: return 2; // Version, Favorites count
        default: return 0;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    SCConfig *cfg = [SCConfig sharedConfig];

    if ((indexPath.section == 0 && indexPath.row == 0) ||
        (indexPath.section == 1 && indexPath.row == 2)) {
        static NSString *switchID = @"SCSwitchCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:switchID];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:switchID];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.font = [UIFont boldSystemFontOfSize:14.0f];
        }
        UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectZero];
        if (indexPath.section == 0) {
            cell.textLabel.text = @"Dùng Máy chủ Proxy";
            sw.on = cfg.useProxyMode;
            [sw addTarget:self action:@selector(proxySwitchChanged:) forControlEvents:UIControlEventValueChanged];
        } else {
            cell.textLabel.text = @"Bỏ qua lỗi chứng chỉ SSL";
            sw.on = cfg.allowInsecureHTTPS;
            [sw addTarget:self action:@selector(sslSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        }
        cell.accessoryView = sw;
        return cell;
    }

    static NSString *detailID = @"SCDetailCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:detailID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:detailID];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:14.0f];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13.0f];
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleBlue;
    cell.textLabel.textColor = [UIColor blackColor];

    if (indexPath.section == 0) {
        if (indexPath.row == 1) {
            cell.textLabel.text = @"Địa chỉ Proxy";
            cell.detailTextLabel.text = cfg.proxyBaseURL.length > 0 ? cfg.proxyBaseURL : @"Chưa nhập";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = self.isTesting ? @"Đang kiểm tra kết nối..." : @"Kiểm tra kết nối ngay";
            cell.textLabel.textColor = [SCUIHelpers soundCloudOrange];
            cell.detailTextLabel.text = cfg.isProxyConfiguredAndEnabled ? @"Proxy" : @"Trực tiếp";
        }
    } else if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"Client ID thủ công";
            NSString *cid = cfg.customClientID;
            if (cid.length > 0) {
                cell.detailTextLabel.text = cid.length > 10 ? [[cid substringToIndex:10] stringByAppendingString:@"..."] : cid;
            } else if (cfg.cachedClientID.length > 0) {
                cell.detailTextLabel.text = @"Tự động (đã lưu)";
            } else {
                cell.detailTextLabel.text = @"Tự động";
            }
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"Làm mới Client ID tự động";
            cell.textLabel.textColor = [SCUIHelpers soundCloudOrange];
            cell.detailTextLabel.text = @"";
        }
    } else if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            unsigned long long bytes = [[SCImageLoader sharedLoader] temporaryCacheSizeBytes];
            double mb = (double)bytes / (1024.0 * 1024.0);
            cell.textLabel.text = @"Xoá bộ đệm ảnh tạm";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1f MB", mb];
        } else {
            NSUInteger histCount = [[SCFavoritesManager sharedManager] recentHistory].count;
            cell.textLabel.text = @"Xoá lịch sử nghe gần đây";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu bài", (unsigned long)histCount];
        }
    } else if (indexPath.section == 3) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"SoundCloud6 (iOS 6.1.3)";
            cell.detailTextLabel.text = @"v1.1.1 (armv7 + TLS 1.2)";
        } else {
            NSUInteger favCount = [[SCFavoritesManager sharedManager] favorites].count;
            cell.textLabel.text = @"Bài hát yêu thích đã lưu";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu bài (Offline)", (unsigned long)favCount];
        }
    }

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    SCConfig *cfg = [SCConfig sharedConfig];

    if (indexPath.section == 0) {
        if (indexPath.row == 1) {
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Địa chỉ máy chủ Proxy"
                                                            message:@"Nhập địa chỉ HTTP chạy sc_relay.py (VD: http://192.168.1.100:8086):"
                                                           delegate:self
                                                  cancelButtonTitle:@"Huỷ"
                                                  otherButtonTitles:@"Lưu", nil];
            alert.tag = SCSettingsAlertProxyURL;
            alert.alertViewStyle = UIAlertViewStylePlainTextInput;
            UITextField *tf = [alert textFieldAtIndex:0];
            tf.text = cfg.proxyBaseURL;
            tf.keyboardType = UIKeyboardTypeURL;
            tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
            tf.autocorrectionType = UITextAutocapitalizationTypeNo;
            [alert show];
        } else if (indexPath.row == 2) {
            [self runConnectionTest];
        }
    } else if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Client ID thủ công"
                                                            message:@"Để trống để tự động trích xuất từ SoundCloud:"
                                                           delegate:self
                                                  cancelButtonTitle:@"Huỷ"
                                                  otherButtonTitles:@"Lưu", nil];
            alert.tag = SCSettingsAlertClientID;
            alert.alertViewStyle = UIAlertViewStylePlainTextInput;
            UITextField *tf = [alert textFieldAtIndex:0];
            tf.text = cfg.customClientID;
            tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
            tf.autocorrectionType = UITextAutocorrectionTypeNo;
            [alert show];
        } else if (indexPath.row == 1) {
            cfg.cachedClientID = @"";
            [[SCAPIClient sharedClient] refreshClientIDWithCompletion:^(NSString *clientID, NSError *error) {
                NSString *msg = error ? error.localizedDescription : [NSString stringWithFormat:@"Đã cập nhật client_id mới thành công!\n(%@)", clientID];
                UIAlertView *a = [[UIAlertView alloc] initWithTitle:(error ? @"Thất bại" : @"Thành công")
                                                            message:msg
                                                           delegate:nil
                                                  cancelButtonTitle:@"Đóng"
                                                  otherButtonTitles:nil];
                [a show];
                [self.tableView reloadData];
            }];
        }
    } else if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            [[SCImageLoader sharedLoader] clearTemporaryCache];
            [self.tableView reloadData];
            UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"Đã xoá bộ đệm"
                                                        message:@"Đã giải phóng ảnh tạm (ảnh bài hát Yêu thích vẫn được giữ lại)."
                                                       delegate:nil
                                              cancelButtonTitle:@"OK"
                                              otherButtonTitles:nil];
            [a show];
        } else if (indexPath.row == 1) {
            [[SCFavoritesManager sharedManager] clearHistory];
            [self.tableView reloadData];
        }
    }
}

#pragma mark - Controls & Alerts

- (void)proxySwitchChanged:(UISwitch *)sender {
    [SCConfig sharedConfig].useProxyMode = sender.on;
    [self.tableView reloadData];
}

- (void)sslSwitchChanged:(UISwitch *)sender {
    [SCConfig sharedConfig].allowInsecureHTTPS = sender.on;
}

- (void)runConnectionTest {
    if (self.isTesting) return;
    self.isTesting = YES;
    [self.tableView reloadData];

    __weak typeof(self) weakSelf = self;
    [[SCAPIClient sharedClient] testConnectionWithCompletion:^(BOOL success, NSString *message) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.isTesting = NO;
        [strongSelf.tableView reloadData];
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:(success ? @"Kết nối thành công" : @"Lỗi kết nối")
                                                        message:message
                                                       delegate:nil
                                              cancelButtonTitle:@"Đóng"
                                              otherButtonTitles:nil];
        [alert show];
    }];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == alertView.cancelButtonIndex) return;
    NSString *text = [alertView textFieldAtIndex:0].text ?: @"";
    if (alertView.tag == SCSettingsAlertProxyURL) {
        [SCConfig sharedConfig].proxyBaseURL = text;
        if (text.length > 0) {
            [SCConfig sharedConfig].useProxyMode = YES;
        }
    } else if (alertView.tag == SCSettingsAlertClientID) {
        [SCConfig sharedConfig].customClientID = text;
    }
    [self.tableView reloadData];
}

@end
