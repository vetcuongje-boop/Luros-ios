// SPDX-License-Identifier: MIT
#import "CCSettingsTable.h"

#import "CCPrefs.h"

typedef NS_ENUM(NSInteger, CCRowKind) { CCRowSwitch, CCRowSlider, CCRowButton, CCRowChoice, CCRowStatus, CCRowResult };

@interface CCSettingRow : NSObject
@property(nonatomic) CCRowKind kind;
@property(nonatomic, copy) NSString *key;  // of a button: what it does
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *icon;
@property(nonatomic) double low, high, step;
@property(nonatomic, copy) NSArray<NSString *> *choices;  // the setting is the number of one
@property(nonatomic, copy) NSString * (^format)(double value);
@property(nonatomic) CCMode mode;  // of a result
@end
@implementation CCSettingRow
@end

@interface CCSettingCell : UITableViewCell
- (instancetype)initWithRow:(CCSettingRow *)row overlay:(BOOL)overlay;
- (void)refresh;
@end

@implementation CCSettingCell {
    CCSettingRow *_row;
    UISwitch *_switch;
    UISlider *_slider;
    UISegmentedControl *_choice;
    UILabel *_value, *_result;
    double _written;
}

- (instancetype)initWithRow:(CCSettingRow *)row overlay:(BOOL)overlay {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (self == nil) return nil;
    _row = row;
    self.selectionStyle = row.kind == CCRowButton ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    if (overlay) self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];

    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:row.icon]];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.tintColor = row.kind == CCRowButton ? UIColor.systemBlueColor : UIColor.systemTealColor;
    UILabel *title = [UILabel new];
    title.text = row.title;
    title.font = [UIFont systemFontOfSize:16];
    title.adjustsFontSizeToFitWidth = YES;
    title.minimumScaleFactor = 0.7;
    if (row.kind == CCRowButton) title.textColor = UIColor.systemBlueColor;

    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObjects:icon, title, nil];
    if (row.kind == CCRowSwitch) {
        _switch = [UISwitch new];
        [_switch addTarget:self action:@selector(switched) forControlEvents:UIControlEventValueChanged];
        [views addObject:_switch];
    } else if (row.kind == CCRowChoice) {
        _choice = [[UISegmentedControl alloc] initWithItems:row.choices];
        _choice.accessibilityLabel = row.title;
        [_choice addTarget:self action:@selector(chosen) forControlEvents:UIControlEventValueChanged];
        [views addObject:_choice];
    } else if (row.kind == CCRowSlider || row.kind == CCRowStatus) {
        _value = [UILabel new];
        _value.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold];
        _value.textColor = UIColor.secondaryLabelColor;
        [views addObject:_value];
    }
    if (row.kind == CCRowResult) {
        _result = [UILabel new];
        _result.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
        _result.textColor = UIColor.secondaryLabelColor;
        _result.numberOfLines = 2;
        _result.adjustsFontSizeToFitWidth = YES;
        _result.minimumScaleFactor = 0.7;
        [views addObject:_result];
    }
    if (row.kind == CCRowSlider) {
        _slider = [UISlider new];
        _slider.minimumValue = (float)row.low;
        _slider.maximumValue = (float)row.high;
        _slider.accessibilityLabel = row.title;
        [_slider addTarget:self action:@selector(slid) forControlEvents:UIControlEventValueChanged];
        [views addObject:_slider];
    }
    UIView *content = self.contentView;
    UILayoutGuide *margins = content.layoutMarginsGuide;
    for (UIView *view in views) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:view];
    }
    UIView *trailing = _switch ?: _value;
    [trailing setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [trailing setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    NSMutableArray<NSLayoutConstraint *> *constraints = [NSMutableArray arrayWithArray:@[
        [icon.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [icon.widthAnchor constraintEqualToConstant:24],
        [icon.heightAnchor constraintEqualToConstant:22],
        [icon.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:12],
        [title.centerYAnchor constraintEqualToAnchor:content.topAnchor constant:22],
    ]];
    if (trailing != nil) {
        [constraints addObjectsFromArray:@[
            [trailing.leadingAnchor constraintGreaterThanOrEqualToAnchor:title.trailingAnchor constant:8],
            [trailing.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [trailing.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        ]];
    } else {
        [constraints addObject:[title.trailingAnchor constraintLessThanOrEqualToAnchor:margins.trailingAnchor]];
    }
    UIView *below = _slider ?: _choice ?: _result;
    if (below != nil) {
        [constraints addObjectsFromArray:@[
            [below.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [below.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [below.centerYAnchor constraintEqualToAnchor:content.topAnchor constant:56],
        ]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
    [self refresh];
    return self;
}

- (void)refresh {
    if (_switch != nil) [_switch setOn:CCPref(_row.key).boolValue animated:self.window != nil];
    if (_slider != nil && !_slider.tracking) {
        _written = CCPref(_row.key).doubleValue;
        _slider.value = (float)_written;
        _value.text = _row.format(_written);
    }
    if (_choice != nil) {
        NSInteger chosen = CCPref(_row.key).integerValue;
        _choice.selectedSegmentIndex = chosen >= 0 && chosen < (NSInteger)_row.choices.count ? chosen : 0;
    }
    if (_row.kind == CCRowStatus) _value.text = CCPowerText();
    if (_result != nil) _result.text = [self resultText];
}

static NSString *Clock(NSNumber *mhz) {
    return mhz.doubleValue > 0 ? [NSString stringWithFormat:@"%.0f", mhz.doubleValue] : @"--";
}

- (NSString *)resultText {
    if (CCPowerState(CC_CHECK_STATE) == (uint64_t)_row.mode + 1) return @"Đang đo, đợi khoảng 7 giây…";
    NSArray<NSNumber *> *mhz = CFBridgingRelease(
        CFPreferencesCopyAppValue((__bridge CFStringRef)CCCheckKey(_row.mode), CFSTR(CC_PACKAGE_ID)));
    if (![mhz isKindOfClass:NSArray.class] || mhz.count != 5) return @"Chưa đo";
    for (id value in mhz) {
        if (![value isKindOfClass:NSNumber.class]) return @"Chưa đo";
    }
    return [NSString stringWithFormat:@"Tự đo: P %@ · E %@ · lúc vừa chạy %@\niOS báo: P %@ · E %@", Clock(mhz[1]),
                                      Clock(mhz[2]), Clock(mhz[0]), Clock(mhz[3]), Clock(mhz[4])];
}

- (void)chosen {
    CCSetPref(_row.key, @(_choice.selectedSegmentIndex));
}

- (void)switched {
    CCSetPref(_row.key, @(_switch.on));
}

- (void)slid {
    double value = round(_slider.value / _row.step) * _row.step;
    value = MIN(MAX(value, _row.low), _row.high);
    if (fabs(value - _written) < _row.step / 2) return;
    _written = value;
    _value.text = _row.format(value);
    CCSetPref(_row.key, @(value));
}

@end

@interface CCSettingSection : NSObject
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *footer;
@property(nonatomic, copy) NSArray<CCSettingRow *> *rows;
@property(nonatomic, copy) NSArray<CCSettingCell *> *cells;
@end
@implementation CCSettingSection
@end

static CCSettingRow *Switch(NSString *key, NSString *icon, NSString *title) {
    CCSettingRow *row = [CCSettingRow new];
    row.kind = CCRowSwitch;
    row.key = key;
    row.icon = icon;
    row.title = title;
    return row;
}

static CCSettingRow *Button(NSString *key, NSString *icon, NSString *title) {
    CCSettingRow *row = Switch(key, icon, title);
    row.kind = CCRowButton;
    return row;
}

static CCSettingRow *Slider(NSString *key, NSString *icon, NSString *title, double low, double high, double step,
                            NSString * (^format)(double)) {
    CCSettingRow *row = Switch(key, icon, title);
    row.kind = CCRowSlider;
    row.low = low;
    row.high = high;
    row.step = step;
    row.format = format;
    return row;
}

static CCSettingRow *Choice(NSString *key, NSString *icon, NSString *title, NSArray<NSString *> *choices) {
    CCSettingRow *row = Switch(key, icon, title);
    row.kind = CCRowChoice;
    row.choices = choices;
    return row;
}

static CCSettingRow *PowerStatus(NSString *icon, NSString *title) {
    CCSettingRow *row = Switch(@"", icon, title);
    row.kind = CCRowStatus;
    return row;
}

static CCSettingRow *Result(CCMode mode, NSString *icon, NSString *title) {
    CCSettingRow *row = Switch(@"", icon, title);
    row.kind = CCRowResult;
    row.mode = mode;
    return row;
}

static CCSettingSection *Section(NSString *title, NSString *footer, NSArray<CCSettingRow *> *rows) {
    CCSettingSection *section = [CCSettingSection new];
    section.title = title;
    section.footer = footer;
    section.rows = rows;
    return section;
}

@implementation CCSettingsTable {
    BOOL _overlay;
    NSArray<CCSettingSection *> *_sections;
    int _token, _powerToken, _forceToken, _checkToken;
}

- (instancetype)initForOverlay:(BOOL)overlay {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self == nil) return nil;
    _overlay = overlay;
    _token = _powerToken = _forceToken = _checkToken = NOTIFY_TOKEN_INVALID;
    NSString * (^percent)(double) = ^(double value) {
        return [NSString stringWithFormat:@"%.0f%%", value * 100];
    };
    _sections = @[
        Section(@"Bảng đo", @"Trên bảng: kéo để di chuyển, chạm để đổi đầy đủ / một dòng, giữ để copy báo cáo.", @[
            Switch(@"enabled", @"power", @"Bật CoreClock"),
            Switch(@"compact", @"rectangle.compress.vertical", @"Thu gọn một dòng"),
            Switch(@"locked", @"lock.fill", @"Khoá vị trí"),
        ]),
        Section(@"Hiệu năng CPU",
                @"Có tác dụng ngay, không cần respring.\n\n"
                @"Tiết kiệm: khi máy bận, giữ nhân mạnh (P) quanh mức xung đã đặt. Máy rảnh thì xung vẫn tự xuống thấp hơn "
                @"cho đỡ hao pin.\n\n"
                @"Chơi game: khi máy nóng, iOS không được hạ CPU dưới mức đã đặt.\n\n"
                @"Ép xung: bắt mọi nhân chạy xung cao liên tục, kể cả khi máy rảnh. Rất nóng và rất hao pin, tự dừng khi "
                @"tắt màn hình.\n\n"
                @"Chơi game và Ép xung tự tạm ngưng khi pin tới 45 °C hoặc iOS báo nóng nặng, máy nguội thì chạy tiếp.",
                @[
                    Choice(@"mode", @"gauge", @"Chế độ", @[ @"Thường", @"Tiết kiệm", @"Chơi game", @"Ép xung" ]),
                    PowerStatus(@"checkmark.seal.fill", @"Trạng thái"),
                    Slider(@"saverClock", @"leaf.fill", @"Tiết kiệm: giữ xung", 600, 2400, 100, ^(double value) {
                        return [NSString stringWithFormat:@"%.0f MHz", value];
                    }),
                    Switch(@"saver30", @"film", @"Tiết kiệm: khoá 30 fps"),
                    Slider(@"gameFloor", @"gamecontroller.fill", @"Chơi game: giữ từ", 0.5, 1, 0.05, percent),
                ]),
        Section(@"Xung thật hay ảo",
                @"\"Tự đo\" không dùng số của iOS: CoreClock cho từng nhân làm một số phép tính biết trước rồi bấm giờ. Nhân "
                @"chạy chậm thì không thể ra số cao, nên khớp với \"iOS báo\" là số thật.\n\n"
                @"Chọn từng chế độ ở trên rồi bấm đo để so sánh. Tiết kiệm phải thấp hơn Thường ở P. Ép xung phải cao hơn "
                @"Thường ở \"lúc vừa chạy\"; còn P và E thì gần bằng nhau, vì khi đo máy bận hết cỡ nên chế độ nào cũng lên "
                @"xung.",
                @[
                    Button(@"check", @"stopwatch", @"Đo chế độ đang bật (7 giây)"),
                    Result(CCModeNormal, @"circle", @"Thường"),
                    Result(CCModeSaver, @"leaf.fill", @"Tiết kiệm"),
                    Result(CCModeGame, @"gamecontroller.fill", @"Chơi game"),
                    Result(CCModeForce, @"bolt.fill", @"Ép xung"),
                ]),
        Section(@"Giao diện", nil, @[
            Slider(@"scale", @"arrow.up.left.and.arrow.down.right", @"Kích thước", 0.5, 1.8, 0.05, percent),
            Slider(@"corner", @"square.dashed", @"Bo tròn góc", 0, 32, 1, ^(double value) {
                return [NSString stringWithFormat:@"%.0f", value];
            }),
            Slider(@"background", @"circle.lefthalf.filled", @"Độ đậm nền", 0, 1, 0.02, percent),
            Slider(@"text", @"textformat.123", @"Độ đậm chữ số", 0.2, 1, 0.02, percent),
        ]),
        Section(@"Tốc độ đo", @"Càng nhanh càng hao pin. Nhiệt độ, pin, RAM và mạng cập nhật nhanh nhất mỗi giây một lần.", @[
            Slider(@"interval", @"timer", @"Đo mỗi", 0.1, 5, 0.1, ^(double value) {
                return [NSString stringWithFormat:@"%.1f giây", value];
            }),
        ]),
        Section(@"CPU và GPU", nil, @[
            Switch(@"showCPU", @"cpu.fill", @"CPU"),
            Switch(@"showCores", @"list.number", @"Từng nhân CPU"),
            Switch(@"showGPU", @"cube.fill", @"GPU"),
            Switch(@"showClock", @"speedometer", @"Xung nhịp (MHz)"),
            Switch(@"showLoad", @"percent", @"Mức tải (%)"),
            Switch(@"showBars", @"chart.bar.fill", @"Thanh mức tải"),
        ]),
        Section(@"Máy", @"Các mục này hiện ở dạng bảng đầy đủ. \"--\" là máy không cho đọc.", @[
            Switch(@"showDevice", @"iphone", @"Tên máy, chip, thời gian bật"),
            Switch(@"showTemperature", @"thermometer", @"Nhiệt độ chip"),
            Switch(@"showBattery", @"battery.100", @"Pin và nhiệt độ pin"),
            Switch(@"showPower", @"bolt.fill", @"Công suất sạc / xả"),
            Switch(@"showMemory", @"memorychip", @"RAM"),
            Switch(@"showNetwork", @"arrow.up.arrow.down", @"Tốc độ mạng"),
            Switch(@"showStorage", @"internaldrive.fill", @"Bộ nhớ trống"),
            Switch(@"showHealth", @"heart.fill", @"Sức khoẻ pin, số lần sạc"),
            Switch(@"showThermal", @"flame.fill", @"Mức nhiệt iOS"),
            Switch(@"showMode", @"gauge", @"Chế độ hiệu năng đang bật"),
        ]),
        Section(nil, @"CoreClock " CC_VERSION, @[
            Button(@"position", @"arrow.up.left", @"Đưa bảng về góc trên"),
            Button(@"defaults", @"arrow.counterclockwise", @"Khôi phục mặc định"),
        ]),
    ];
    return self;
}

- (void)dealloc {
    if (_token != NOTIFY_TOKEN_INVALID) notify_cancel(_token);
    if (_powerToken != NOTIFY_TOKEN_INVALID) notify_cancel(_powerToken);
    if (_forceToken != NOTIFY_TOKEN_INVALID) notify_cancel(_forceToken);
    if (_checkToken != NOTIFY_TOKEN_INVALID) notify_cancel(_checkToken);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (_overlay) {
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        self.tableView.backgroundColor = UIColor.clearColor;
        self.tableView.backgroundView = nil;
    }
    for (CCSettingSection *section in _sections) {
        NSMutableArray *cells = [NSMutableArray array];
        for (CCSettingRow *row in section.rows) [cells addObject:[[CCSettingCell alloc] initWithRow:row overlay:_overlay]];
        section.cells = cells;
    }
    __weak CCSettingsTable *weakSelf = self;
    notify_register_dispatch(CC_CHANGED, &_token, dispatch_get_main_queue(), ^(int token) {
        (void)token;
        [weakSelf refresh];
    });
    void (^changed)(int) = ^(int token) {
        (void)token;
        [weakSelf refresh];
    };
    notify_register_dispatch(CC_POWER_STATUS, &_powerToken, dispatch_get_main_queue(), changed);
    notify_register_dispatch(CC_POWER_FORCE, &_forceToken, dispatch_get_main_queue(), changed);
    notify_register_dispatch(CC_CHECK_STATE, &_checkToken, dispatch_get_main_queue(), changed);
}

- (void)refresh {
    if (!self.viewLoaded) return;
    CFPreferencesAppSynchronize(CFSTR(CC_PACKAGE_ID));
    for (CCSettingSection *section in _sections) {
        for (CCSettingCell *cell in section.cells) [cell refresh];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return (NSInteger)_sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    return (NSInteger)_sections[(NSUInteger)section].rows.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView;
    return _sections[(NSUInteger)section].title;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView;
    return _sections[(NSUInteger)section].footer;
}

// The table is short: every cell exists once and is never reused.
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    (void)tableView;
    return _sections[(NSUInteger)path.section].cells[(NSUInteger)path.row];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)path {
    (void)tableView;
    CCRowKind kind = _sections[(NSUInteger)path.section].rows[(NSUInteger)path.row].kind;
    return kind == CCRowSlider || kind == CCRowChoice || kind == CCRowResult ? 80 : 44;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    CCSettingRow *row = _sections[(NSUInteger)path.section].rows[(NSUInteger)path.row];
    if (row.kind != CCRowButton) return;
    if ([row.key isEqualToString:@"check"]) {
        notify_post(CC_CHECK_START);
        return;
    }
    if ([row.key isEqualToString:@"defaults"]) {
        for (NSString *key in CCDefaults()) {
            CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL, CFSTR(CC_PACKAGE_ID));
        }
    }
    CCSetPref(@"origin", nil);
    [self refresh];
}

@end
