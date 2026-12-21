#include "../native/metal_deadline.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    const uint64_t period=400000, target=5*period;
    assert(!metal_finish(target,0,period));
    assert(!metal_finish(target+period,target,period));
    assert(!metal_finish(target+10*period,target,period));
    assert(metal_finish(target-period*3/8,target,period)==target);
    assert(metal_finish(target,target,period)==target+120000);
    assert(metal_finish(target+20000,target,period)==target+140000);
    assert(metal_drawable_finish(target,0)==target);
    assert(metal_drawable_finish(target-1000,target)==target);
    assert(metal_drawable_finish(target+1,target)==target+1);
    assert(metal_drawable_finish(target+10*period,target)==target+10*period);
    // Long sequences of on-time submissions stay locked to the clock.
    uint64_t next=target;
    for(unsigned i=0;i<5400;i++) {
        uint64_t now=next-period*3/8+i%1000;
        next=metal_finish(now,next,period)+period;
        assert(next==target+(i+1)*period);
    }
    puts("PASS drawable deadlines, start, late swaps, long stalls and 5,400 stable deadlines");
}
