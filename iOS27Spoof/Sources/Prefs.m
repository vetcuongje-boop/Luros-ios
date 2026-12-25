// Settings pane for iOS27Spoof: global version + per-app whitelist.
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

static id ISValue(NSString *key) {
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)ISDomain));
    if (value) return value;
    if ([key isEqualToString:@"enabled"]) return @YES;
    if ([key isEqualToString:@"version"]) return @"27.0";
    if ([key isEqualToString:@"kernel"]) return @"27.0.0";
    if ([key isEqualToString:@"build"]) return @"27A1";
    return @"";
}

static void ISSyncToState(void) {
    ISSaveConfig([ISValue(@"enabled") boolValue], YES, NO,
                 ISValue(@"version"), ISValue(@"kernel"), ISValue(@"build"));
}

@interface ISPRootListController : PSListController
@end

@implementation ISPRootListController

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
    [apps sortUsingComparator:^NSComparisonResult(LSApplicationProxy *a, LSApplicationProxy *b) {
        return [a.localizedName localizedCaseInsensitiveCompare:b.localizedName ?: @""];
    }];
    return apps;
}

- (NSMutableArray *)specifiers {
    if (_specifiers) return _specifiers;
    NSMutableArray *list = [NSMutableArray array];

    [list addObject:[self group:@"App Store"
        footer:@"App Store / appstored / installd luôn được giả phiên bản để tải được bản đầy đủ mọi app, không cần tick ở danh sách bên dưới."]];
    [list addObject:[self toggle:@"Bật giả phiên bản" key:@"enabled"]];
    [list addObject:[self field:@"Phiên bản hiển thị" key:@"version" placeholder:@"27.0"]];
    [list addObject:[self field:@"Phiên bản kernel" key:@"kernel" placeholder:@"27.0.0"]];
    [list addObject:[self field:@"Mã build" key:@"build" placeholder:@"27A1"]];
    [list addObject:[self button:@"Áp dụng ngay" action:@selector(apply)]];

    NSArray *apps = [self installedThirdPartyApps];
    [list addObject:[self group:[NSString stringWithFormat:@"Chọn app được giả (%lu app, mặc định tất cả TẮT)", (unsigned long)apps.count]
        footer:@"Sau khi cài app từ App Store, vào đây bật công tắc của app đó để nó thấy iOS 27.0. Tắt công tắc để app về số thật. Đóng hẳn app rồi mở lại sau khi đổi."]];

    NSArray *whitelist = ISWhitelistedApps();
    for (LSApplicationProxy *app in apps) {
        NSString *bid = app.applicationIdentifier;
        PSSpecifier *s = [self toggle:app.localizedName key:bid];
        [s setProperty:bid forKey:@"id"];
        if ([whitelist containsObject:bid]) {
            [s setProperty:@"1" forKey:@"value"];
        }
        if ([app respondsToSelector:@selector(iconForDisplay)]) {
            UIImage *icon = [app performSelector:@selector(iconForDisplay)];
            if (icon) [s setProperty:icon forKey:@"iconImage"];
        }
        [list addObject:s];
    }

    [list addObject:[self button:@"Làm mới danh sách app" action:@selector(refreshApps)]];
    [list addObject:[self button:@"Xem nhật ký chẩn đoán" action:@selector(showLog)]];
    [list addObject:[self group:@"Lưu ý"
        footer:@"Chỉ đổi số phiên bản, không cấp API thật của iOS 27; app dùng API mới có thể crash. Tắt công tắc ‘Bật giả phiên bản’ để trả lại toàn bộ số thật."]];

    _specifiers = list;
    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if ([key isEqualToString:@"enabled"] || [key isEqualToString:@"version"] ||
        [key isEqualToString:@"kernel"] || [key isEqualToString:@"build"]) {
        return ISValue(key);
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
        ISSyncToState();
        return;
    }
    ISSetAppWhitelisted(key, [value boolValue]);
}

- (void)refreshApps {
    _specifiers = nil;
    [self reloadSpecifiers];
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
    ISSyncToState();
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Đã áp dụng"
                         message:@"Đóng hẳn app đang mở rồi mở lại để nhận phiên bản mới. App Store và installd đã cập nhật."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
