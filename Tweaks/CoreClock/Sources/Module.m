// SPDX-License-Identifier: MIT
//
// The Control Center button, loaded by CCSupport. Tap: panel on or off. Hold:
// every setting.
#import <UIKit/UIKit.h>

#import "CCPrefs.h"
#import "CCSettingsTable.h"

// From ControlCenterUIKit.framework, which has no public header.
@protocol CCUIContentModuleContentViewController <NSObject>
@property(nonatomic, readonly) double preferredExpandedContentHeight;
@end

@protocol CCUIContentModule <NSObject>
@property(nonatomic, readonly) UIViewController<CCUIContentModuleContentViewController> *contentViewController;
@end

@interface CCUIButtonModuleViewController : UIViewController <CCUIContentModuleContentViewController>
@property(nonatomic, readonly) UIControl *buttonView;
@property(nonatomic, retain) UIImage *glyphImage;
@property(nonatomic, retain) UIImage *selectedGlyphImage;
@property(nonatomic, retain) UIColor *selectedGlyphColor;
@property(nonatomic, getter=isSelected) BOOL selected;
- (void)buttonTapped:(id)sender forEvent:(id)event;
- (void)willTransitionToExpandedContentMode:(BOOL)expanded;
- (void)didTransitionToExpandedContentMode:(BOOL)expanded;
@end

@interface CoreClockModuleController : CCUIButtonModuleViewController
@end

@implementation CoreClockModuleController {
    CCSettingsTable *_table;
    int _token;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:28
                                                                                      weight:UIImageSymbolWeightRegular];
    UIImage *glyph = [[UIImage systemImageNamed:@"cpu.fill" withConfiguration:size]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    self.glyphImage = glyph;
    self.selectedGlyphImage = glyph;
    self.selectedGlyphColor = UIColor.systemTealColor;
    self.selected = CCPref(@"enabled").boolValue;
    self.view.accessibilityLabel = @"CoreClock";
    __weak CoreClockModuleController *weakSelf = self;
    notify_register_dispatch(CC_CHANGED, &_token, dispatch_get_main_queue(), ^(int token) {
        (void)token;
        CFPreferencesAppSynchronize(CFSTR(CC_PACKAGE_ID));
        weakSelf.selected = CCPref(@"enabled").boolValue;
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.selected = CCPref(@"enabled").boolValue;
}

- (void)buttonTapped:(id)sender forEvent:(id)event {
    (void)sender, (void)event;
    BOOL on = !CCPref(@"enabled").boolValue;
    self.selected = on;
    CCSetPref(@"enabled", @(on));
}

// MARK: Opened

- (double)preferredExpandedContentWidth {
    return MIN(UIScreen.mainScreen.bounds.size.width - 48, 380);
}

- (double)preferredExpandedContentHeight {
    return MIN(UIScreen.mainScreen.bounds.size.height * 0.62, 580);
}

- (BOOL)shouldBeginTransitionToExpandedContentModule {
    return YES;
}

- (BOOL)_canShowWhileLocked {
    return YES;
}

// Made the first time it is opened, so that Control Center itself opens as
// fast as before.
- (void)makeTable {
    if (_table != nil) return;
    _table = [[CCSettingsTable alloc] initForOverlay:YES];
    [self addChildViewController:_table];
    _table.view.frame = self.view.bounds;
    _table.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.view.alpha = 0;
    [self.view addSubview:_table.view];
    [_table didMoveToParentViewController:self];
}

- (void)show:(BOOL)expanded {
    _table.view.alpha = expanded ? 1 : 0;
    _table.view.userInteractionEnabled = expanded;
    self.buttonView.alpha = expanded ? 0 : 1;
    self.buttonView.userInteractionEnabled = !expanded;
}

- (void)willTransitionToExpandedContentMode:(BOOL)expanded {
    [super willTransitionToExpandedContentMode:expanded];
    if (expanded) {
        [self makeTable];
        [_table refresh];
    }
    [UIView animateWithDuration:0.25
                     animations:^{
                         [self show:expanded];
                     }];
}

- (void)didTransitionToExpandedContentMode:(BOOL)expanded {
    [super didTransitionToExpandedContentMode:expanded];
    [self show:expanded];
}

@end

@interface CoreClockModule : NSObject <CCUIContentModule>
@end

@implementation CoreClockModule {
    CoreClockModuleController *_controller;
}

- (UIViewController<CCUIContentModuleContentViewController> *)contentViewController {
    if (_controller == nil) _controller = [[CoreClockModuleController alloc] initWithNibName:nil bundle:nil];
    return _controller;
}

@end
