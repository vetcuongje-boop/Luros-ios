// SPDX-License-Identifier: MIT
//
// The page in Settings, opened by PreferenceLoader.
#import <UIKit/UIKit.h>

#import "CCSettingsTable.h"

// From Preferences.framework, which has no public header.
@interface PSViewController : UIViewController
@end

@interface CoreClockPreferencesController : PSViewController
@end

@implementation CoreClockPreferencesController {
    CCSettingsTable *_table;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"CoreClock";
    _table = [[CCSettingsTable alloc] initForOverlay:NO];
    [self addChildViewController:_table];
    _table.view.frame = self.view.bounds;
    _table.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_table.view];
    [_table didMoveToParentViewController:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [_table refresh];
}

@end
