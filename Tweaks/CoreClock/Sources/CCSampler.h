// SPDX-License-Identifier: MIT
#pragma once
#import <Foundation/Foundation.h>

#import "CCLayout.h"

/// Everything here runs on one serial queue.
@interface CCSampler : NSObject
- (void)prepare;
/// Call after a pause or a change of settings: the next reading starts afresh.
- (void)reset;
/// NO while there is nothing to compare with yet.
- (BOOL)sampleInto:(CCModel *)model options:(NSDictionary<NSString *, NSNumber *> *)options;
/// Takes a second.
- (NSString *)report;
@end
