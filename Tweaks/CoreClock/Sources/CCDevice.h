// SPDX-License-Identifier: MIT
#pragma once
#import <Foundation/Foundation.h>

#import "CCLayout.h"

/// Everything around the cores: temperature, battery, memory, network...
@interface CCDevice : NSObject
- (instancetype)initWithIOKit:(bool)hasIOKit;
- (void)reset;
/// Fills in the header and the tiles that are on. Reads at most once a second:
/// the sensors behind them do not change faster.
- (void)readInto:(CCModel *)model options:(NSDictionary<NSString *, NSNumber *> *)options;
- (NSString *)report;
@end
