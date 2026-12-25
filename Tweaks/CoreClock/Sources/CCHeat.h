// SPDX-License-Identifier: MIT
#pragma once
#include <stdbool.h>

/// Reads the battery's temperature and iOS's thermal pressure, and says whether
/// the phone has to cool down (see CCTooHot).
bool CCReadTooHot(bool already);
