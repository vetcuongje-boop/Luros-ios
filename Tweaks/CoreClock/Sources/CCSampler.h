// SPDX-License-Identifier: MIT
#pragma once
#import <Foundation/Foundation.h>

#import "CCLayout.h"

/// The chip, known once any sampler is prepared. 0 before that, but for the
/// number of performance cores, which every iPhone so far has two of.
double CCTopClock(CCKind kind);  // MHz
CCKind CCKindOfCPU(size_t cpu);
int CCPerformanceCores(void);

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
