// SPDX-License-Identifier: MIT
#pragma once
#import <UIKit/UIKit.h>

/// Every setting as one table: the page in Settings and the opened Control
/// Center module both show it.
@interface CCSettingsTable : UITableViewController
/// `overlay`: on Control Center's own dark background.
- (instancetype)initForOverlay:(BOOL)overlay;
/// Reads the settings again.
- (void)refresh;
@end
