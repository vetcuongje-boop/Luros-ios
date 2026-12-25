// SPDX-License-Identifier: MIT
#pragma once
#import "CCPower.h"

/// Passes a mode on to Power.m. With a `clock` in MHz, saver mode holds the
/// performance cores at it: iOS takes a limit in power only, so the clock is
/// measured and the limit moved until it fits. `measuring` false keeps the last
/// limit, for when the screen is off.
void CCGovern(CCPowerRequest request, double clock, bool measuring);
