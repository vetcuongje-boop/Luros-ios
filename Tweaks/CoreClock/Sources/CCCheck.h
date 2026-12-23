// SPDX-License-Identifier: MIT
#pragma once

/// Measures the clocks with timed loops, not with what iOS says, and saves the
/// result for the mode that is on. Takes about 7 seconds. On the main queue.
void CCRunCheck(int mode);
