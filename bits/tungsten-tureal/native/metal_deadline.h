#pragma once
#include <stdint.h>

// All inputs are in absolute Mach ticks. Leave the next submission in
// flight while absorbing a variable swap tail. A GPU miss can consume
// most of the old reserve before we even ask the window to present.
// Keep at least 5 ms at 60 Hz. After a full period lost, restart without
// an extra wait. Never schedule a burst of catch-up frames.
static inline uint64_t metal_finish(uint64_t now,uint64_t target,uint64_t period) {
    if(!target || (now>target && now-target>=period)) return 0;
    uint64_t earliest=now+period*3/10;
    return target>earliest ? target : earliest;
}

// A rendered drawable needs no GL swap reserve. When it arrives late,
// present immediately and schedule from now to avoid catch-up bursts.
static inline uint64_t metal_drawable_finish(uint64_t now,uint64_t target) {
    return target>now ? target : now;
}
