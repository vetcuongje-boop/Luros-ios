// SPDX-License-Identifier: MIT
#pragma once
#include <stdbool.h>

/// Keeps every CPU core at a high clock, until `on` is false or the phone is
/// too hot. On the main queue.
void CCForceCores(bool on);

/// Which of the two ways to the performance cores works; 0: not known yet.
int CCForceWay(void);
