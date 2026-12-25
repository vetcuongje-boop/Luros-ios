// Settings pane for iOS27Spoof: global version + searchable A-Z per-app picker.
#import "State.h"
#import <MobileCoreServices/MobileCoreServices.h>
#import <UIKit/UIKit.h>

static NSString *const ISDomain = @"com.lvc38.ios27spoof";

typedef NS_ENUM(NSInteger, PSCellType) {
    PSGroupCell = 0,
    PSLinkCell = 1,
    PSEditTextCell = 4,
    PSSwitchCell = 6,
    PSButtonCell = 13,
};

@interface PSSpecifier : NSObject
@property (nonatomic, retain) NSString *name;
@property (nonatomic) SEL buttonAction;
+ (instancetype)preferenceSpecifierNamed:(NSString *)name
                                  target:(id)target
                                     set:(SEL)set
                                     get:(SEL)get
                                  detail:(Class)detail
                                    cell:(PSCellType)cell
                                    edit:(Class)edit;
+ (instancetype)groupSpecifierWithName:(NSString *)name;
- (id)propertyForKey:(NSString *)key;
- (void)setProperty:(id)property forKey:(NSString *)key;
@end

@interface PSListController : UIViewController {
    NSMutableArray *_specifiers;
}
- (NSMutableArray *)specifiers;
- (void)reloadSpecifiers;
- (UITableView *)table;
@end

@interface LSApplicationProxy : NSObject
@property (nonatomic, readonly) NSString *applicationIdentifier;
@property (nonatomic, readonly) NSString *localizedName;
@property (nonatomic, readonly) NSURL *bundleURL;
@end

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray<LSApplicationProxy *> *)allApplications;
@end

@interface ISPBaseController : PSListController
@end

@implementation ISPBaseController

- (PSSpecifier *)group:(NSString *)name footer:(NSString *)footer {
    PSSpecifier *group = [PSSpecifier groupSpecifierWithName:name];
    if (footer) [group setProperty:footer forKey:@"footerText"];
    return group;
}

- (PSSpecifier *)toggle:(NSString *)title key:(NSString *)key {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title
                                                    target:self
                                                       set:@selector(setPreferenceValue:specifier:)
                                                       get:@selector(readPreferenceValue:)
                                                    detail:nil
                                                      cell:PSSwitchCell
                                                      edit:nil];
    [s setProperty:key forKey:@"key"];
    [s setProperty:key forKey:@"id"];
    return s;
}

- (PSSpecifier *)field:(NSString *)title key:(NSString *)key placeholder:(NSString *)placeholder {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title
                                                    target:self
                                                       set:@selector(setPreferenceValue:specifier:)
                                                       get:@selector(readPreferenceValue:)
                                                    detail:nil
                                                      cell:PSEditTextCell
                                                      edit:nil];
    [s setProperty:key forKey:@"key"];
    [s setProperty:key forKey:@"id"];
    [s setProperty:placeholder forKey:@"placeholder"];
    return s;
}

- (PSSpecifier *)button:(NSString *)title action:(SEL)action {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title
                                                    target:self
                                                       set:nil
                                                       get:nil
                                                    detail:nil
                                                      cell:PSButtonCell
                                                      edit:nil];
    s.buttonAction = action;
    return s;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if ([key isEqualToString:@"enabled"] || [key isEqualToString:@"version"] ||
        [key isEqualToString:@"kernel"] || [key isEqualToString:@"build"]) {
        id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                               (__bridge CFStringRef)ISDomain));
        if (value) return value;
        if ([key isEqualToString:@"enabled"]) return @YES;
        if ([key isEqualToString:@"version"]) return @"27.0";
        if ([key isEqualToString:@"kernel"]) return @"27.0.0";
        if ([key isEqualToString:@"build"]) return @"27A1";
        return @"";
    }
    return @(ISAppWhitelisted(key));
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if ([key isEqualToString:@"enabled"] || [key isEqualToString:@"version"] ||
        [key isEqualToString:@"kernel"] || [key isEqualToString:@"build"]) {
        CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value,
                                 (__bridge CFStringRef)ISDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)ISDomain);
        [self syncState];
        return;
    }
    ISSetAppWhitelisted(key, [value boolValue]);
}

- (void)syncState {
    BOOL on = YES;
    id raw = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("enabled"),
                                                         (__bridge CFStringRef)ISDomain));
    if (raw) on = [raw boolValue];
    id v = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("version"), (__bridge CFStringRef)ISDomain));
    id k = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("kernel"), (__bridge CFStringRef)ISDomain));
    id b = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("build"), (__bridge CFStringRef)ISDomain));
    ISSaveConfig(on, YES, NO, v ?: @"27.0", k ?: @"27.0.0", b ?: @"27A1");
}

- (NSArray<LSApplicationProxy *> *)installedThirdPartyApps {
    Class workspace = NSClassFromString(@"LSApplicationWorkspace");
    if (!workspace) return @[];
    NSArray *all = [[workspace defaultWorkspace] allApplications] ?: @[];
    NSMutableArray *apps = [NSMutableArray array];
    for (LSApplicationProxy *app in all) {
        NSString *bid = app.applicationIdentifier;
        if (bid.length == 0 || [bid hasPrefix:@"com.apple."]) continue;
        if (!app.localizedName.length) continue;
        [apps addObject:app];
    }
    return apps;
}

- (UIImage *)iconForApp:(LSApplicationProxy *)app {
    if ([app respondsToSelector:@selector(iconForDisplay)]) {
        UIImage *icon = [app performSelector:@selector(iconForDisplay)];
        if (icon) return icon;
    }
    return nil;
}

@end

#pragma mark - App picker sub-page

@interface ISPAppPickerController : ISPBaseController <UISearchBarDelegate> {
    NSArray<LSApplicationProxy *> *_allApps;
    NSArray<LSApplicationProxy *> *_visibleApps;
    UISearchBar *_searchBar;
}
@end

@implementation ISPAppPickerController

- (void)viewDidLoad {
    [super viewDidLoad];
    _allApps = [self installedThirdPartyApps];
    _visibleApps = _allApps;
    _searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    _searchBar.placeholder = @"Tìm theo tên app hoặc bundle ID";
    _searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    _searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _searchBar.delegate = self;
    _searchBar.barStyle = UIBarStyleBlack;
    self.table.tableHeaderView = _searchBar;
}

- (void)attachSearchBar {
    self.table.tableHeaderView = _searchBar;
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    NSString *q = searchText.lowercaseString;
    if (q.length == 0) {
        _visibleApps = _allApps;
    } else {
        NSMutableArray *found = [NSMutableArray array];
        for (LSApplicationProxy *app in _allApps) {
            if ([app.localizedName.lowercaseString containsString:q] ||
                [app.applicationIdentifier.lowercaseString containsString:q]) {
                [found addObject:app];
            }
        }
        _visibleApps = found;
    }
    _specifiers = nil;
    [self reloadSpecifiers];
    [self attachSearchBar];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (void)setVisible:(BOOL)on {
    for (LSApplicationProxy *app in _visibleApps) {
        ISSetAppWhitelisted(app.applicationIdentifier, on);
    }
    _specifiers = nil;
    [self reloadSpecifiers];
    [self attachSearchBar];
}

- (void)ISSelectAllVisible {
    [self setVisible:YES];
}

- (void)ISDeselectAllVisible {
    [self setVisible:NO];
}

- (NSMutableArray *)specifiers {
    if (_specifiers) return _specifiers;
    if (!_allApps) _allApps = [self installedThirdPartyApps];
    if (!_visibleApps) _visibleApps = _allApps;

    NSMutableArray *list = [NSMutableArray array];
    [list addObject:[self group:nil
        footer:@"Bấm công tắc từng app để bật/tắt giả iOS 27. Mặc định tất cả TẮT. Đóng hẳn app rồi mở lại sau khi đổi."]];
    [list addObject:[self button:@"Bật tất cả (đang hiện)" action:@selector(ISSelectAllVisible)]];
    [list addObject:[self button:@"Tắt tất cả (đang hiện)" action:@selector(ISDeselectAllVisible)]];

    UILocalizedIndexedCollation *collation = [UILocalizedIndexedCollation currentCollation];
    NSUInteger sections = collation.sectionTitles.count;
    NSMutableArray *buckets = [NSMutableArray arrayWithCapacity:sections];
    for (NSUInteger i = 0; i < sections; i++) [buckets addObject:[NSMutableArray array]];
    for (LSApplicationProxy *app in _visibleApps) {
        NSInteger s = [collation sectionForObject:app collationStringSelector:@selector(localizedName)];
        if (s >= 0 && (NSUInteger)s < sections) [buckets[s] addObject:app];
    }
    for (NSUInteger i = 0; i < sections; i++) {
        NSArray *bucket = [collation sortedArrayFromArray:buckets[i]
                                  collationStringSelector:@selector(localizedName)];
        if (bucket.count == 0) continue;
        [list addObject:[self group:collation.sectionTitles[i] footer:nil]];
        for (LSApplicationProxy *app in bucket) {
            NSString *bid = app.applicationIdentifier;
            PSSpecifier *s = [self toggle:app.localizedName key:bid];
            UIImage *icon = [self iconForApp:app];
            if (icon) [s setProperty:icon forKey:@"iconImage"];
            [list addObject:s];
        }
    }
    _specifiers = list;
    return _specifiers;
}

@end

#pragma mark - Main page

@interface ISPRootListController : ISPBaseController
@end

@implementation ISPRootListController

- (NSMutableArray *)specifiers {
    if (_specifiers) return _specifiers;
    NSMutableArray *list = [NSMutableArray array];

    [list addObject:[self group:@"App Store"
        footer:@"BẬT công tắc dưới đây → bấm Get/Mua app đòi iOS 18 để Apple cấp license → rồi TẮT công tắc → mở lại App Store, chọn «Tải phiên bản cuối tương thích». App Store, itunesstored, appstored và installd luôn được giả phiên bản."]];
    [list addObject:[self toggle:@"Bật giả phiên bản" key:@"enabled"]];
    [list addObject:[self field:@"Phiên bản hiển thị" key:@"version" placeholder:@"27.0"]];
    [list addObject:[self field:@"Phiên bản kernel" key:@"kernel" placeholder:@"27.0.0"]];
    [list addObject:[self field:@"Mã build" key:@"build" placeholder:@"27A1"]];
    [list addObject:[self button:@"Áp dụng ngay" action:@selector(apply)]];

    NSUInteger total = [self installedThirdPartyApps].count;
    NSUInteger enabled = ISWhitelistedApps().count;
    PSSpecifier *picker = [PSSpecifier preferenceSpecifierNamed:
                           [NSString stringWithFormat:@"Chọn app được giả (%lu/%lu)",
                            (unsigned long)enabled, (unsigned long)total]
                                                         target:self
                                                            set:nil
                                                            get:nil
                                                         detail:[ISPAppPickerController class]
                                                           cell:PSLinkCell
                                                           edit:nil];
    [picker setProperty:@YES forKey:@"isController"];
    [picker setProperty:@"Chọn app" forKey:@"label"];
    [list addObject:[self group:@"Từng app"
        footer:@"Mặc định TẮT HẾT. Vào danh sách, tìm theo tên hoặc bundle ID, bật riêng app cần giả sau khi cài."]];
    [list addObject:picker];
    [list addObject:[self button:@"Xoá nhật ký cũ" action:@selector(clearLog)]];
    [list addObject:[self button:@"Xem nhật ký chẩn đoán" action:@selector(showLog)]];
    [list addObject:[self group:nil
        footer:[NSString stringWithFormat:@"Phiên bản dylib đang nạp: %@ (nếu hiện ‘chưa nạp’ hoặc bản cũ thì Respring lại / cài lại gói).", ISRunningVersion()]]];
    [list addObject:[self group:@"Lưu ý"
        footer:@"Đã thêm lớp API (@available / Swift #available) chỉ cho app bạn tick, cùng hook mua MZBuy và installd. Không thể cấp framework iOS 18 thật từ hệ thống iOS 16.3: app gọi API không tồn tại vẫn có thể crash; hãy tải bản cuối tương thích sau khi mua."]];
    _specifiers = list;
    return _specifiers;
}

- (void)clearLog {
    ISClearLog();
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Đã xoá nhật ký"
                         message:@"Mở lại App Store / app cần thử rồi vào Xem nhật ký để lấy log mới."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showLog {
    NSString *text = ISReadLog();
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Nhật ký iOS27Spoof"
                         message:text
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Sao chép"
                                            style:UIAlertActionStyleDefault
                                          handler:^(UIAlertAction *a) {
        [UIPasteboard generalPasteboard].string = text;
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Đóng"
                                            style:UIAlertActionStyleCancel
                                          handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)apply {
    [self syncState];
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Đã áp dụng"
                         message:@"Đóng hẳn app đang mở rồi mở lại để nhận phiên bản mới. App Store và installd đã cập nhật."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
