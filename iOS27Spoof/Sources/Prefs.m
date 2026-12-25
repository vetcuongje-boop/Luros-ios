// Settings pane for iOS27Spoof.
#import "State.h"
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

static id ISValue(NSString *key) {
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)ISDomain));
    if (value) return value;
    if ([key isEqualToString:@"enabled"] || [key isEqualToString:@"excludeSystem"] ||
        [key isEqualToString:@"thirdParty"]) return @YES;
    if ([key isEqualToString:@"version"]) return @"27.0";
    if ([key isEqualToString:@"kernel"]) return @"27.0.0";
    if ([key isEqualToString:@"build"]) return @"27A1";
    return @"";
}

static void ISSyncToState(void) {
    ISSaveConfig([ISValue(@"enabled") boolValue],
                 [ISValue(@"excludeSystem") boolValue],
                 [ISValue(@"thirdParty") boolValue],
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

- (NSMutableArray *)specifiers {
    if (_specifiers) return _specifiers;
    NSMutableArray *list = [NSMutableArray array];
    [list addObject:[self group:@"Giả phiên bản"
        footer:@"Báo iOS 27.0 cho App Store, installd và app bên thứ ba trên iOS 16.3. App Store và installd luôn được giả để tải/cài app mới; các app hệ thống khác giữ nguyên số thật."]];
    [list addObject:[self toggle:@"Bật giả phiên bản" key:@"enabled"]];
    [list addObject:[self toggle:@"Ngoại trừ app hệ thống" key:@"excludeSystem"]];
    [list addObject:[self toggle:@"Giả cho app bên thứ ba" key:@"thirdParty"]];
    [list addObject:[self field:@"Phiên bản hiển thị" key:@"version" placeholder:@"27.0"]];
    [list addObject:[self field:@"Phiên bản kernel" key:@"kernel" placeholder:@"27.0.0"]];
    [list addObject:[self field:@"Mã build" key:@"build" placeholder:@"27A1"]];

    PSSpecifier *apply = [PSSpecifier preferenceSpecifierNamed:@"Áp dụng ngay"
                                                        target:self
                                                           set:nil
                                                           get:nil
                                                        detail:nil
                                                          cell:PSButtonCell
                                                          edit:nil];
    apply.buttonAction = @selector(apply);
    [list addObject:apply];

    PSSpecifier *log = [PSSpecifier preferenceSpecifierNamed:@"Xem nhật ký chẩn đoán"
                                                      target:self
                                                         set:nil
                                                         get:nil
                                                      detail:nil
                                                        cell:PSButtonCell
                                                        edit:nil];
    log.buttonAction = @selector(showLog);
    [list addObject:log];

    [list addObject:[self group:@"Lưu ý"
        footer:@"Chỉ đổi số phiên bản, không cấp framework/API thật của iOS 27. App dùng API có từ iOS 17+ vẫn có thể crash. Sau khi đổi, đóng hẳn app rồi mở lại (vuốt lên từ dock); App Store/installd đọc lại ngay. Tắt công tắc để trả về iOS thật."]];
    _specifiers = list;
    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    return ISValue([specifier propertyForKey:@"key"]);
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)ISDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)ISDomain);
    ISSyncToState();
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
