// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>

// Turns iOS's island on or off through MobileGestalt's cache, as VisibleIsland
// does; a respring shows it. Returns NO if it could not. *message says what
// happened, in a line to show.
BOOL IBSetIslandCache(BOOL on, NSString **message);

// Whether the island was turned on here, and can be put back.
BOOL IBHasIslandBackup(void);
