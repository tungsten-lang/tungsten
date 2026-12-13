use spec
use ../lib/fault_schedule

describe "Fault schedule" ->
  it "keeps separate alarm bursts and acknowledges neighbors before reset" ->
    trace = i64[8]
    trace[0] = 1
    trace[1] = 2
    trace[2] = -2
    trace[3] = -1
    trace[4] = 3
    trace[5] = 2
    trace[6] = -3
    trace[7] = -2
    stars = i64[3]
    stars[0] = 3
    stars[1] = 7
    stars[2] = 6
    plan = i32[8]
    silent = i32[8]
    expect(wassat_fault_plan(trace,stars,plan,silent,clock_ms()+1000)).to eq(1)
    expect(plan[0]).to eq(1)
    expect(plan[3]).to eq(3)
    expect(silent[2]).to eq(2)
    expect(silent[6]).to eq(2)
    expect(silent[1]).to eq(0)

  it "declines when both alarms would have to originate without a reset" ->
    trace = i64[2]
    trace[0] = 1
    trace[1] = 1
    stars = i64[1]
    stars[0] = 1
    expect(wassat_fault_plan(trace,stars,i32[2],i32[2],clock_ms()+1000)).to eq(0)
    trace[1] = -1
    expect(wassat_fault_plan(trace,stars,i32[2],i32[2],clock_ms()-1)).to eq(0)

  it "orders clipped windows and rejects a missing selector" ->
    # Three observations, in the order middle, last, first. Each
    # selector variable follows a prefix variable. A unit ends a group.
    events = i64[8]
    events[2] = 5
    events[3] = 6
    events[6] = 7
    events[7] = 8
    obs = i32[115]
    ends = i8[115]
    obs[102] = 17
    obs[104] = 37
    obs[106] = 57
    ends[105] = 1
    obs[108] = 36
    obs[110] = 56
    ends[109] = 1
    obs[112] = 15
    obs[114] = 35
    ends[113] = 1
    values = i8[115]
    trace = i64[3]
    expect(wassat_fault_windows(10,100,events,obs,ends,trace,values)).to eq(1)
    expect(trace[0]).to eq(1)
    expect(trace[1]).to eq(2)
    expect(trace[2]).to eq(-1)
    expect(values[102]).to eq(-1)
    expect(values[104]).to eq(1)
    expect(values[110]).to eq(1)
    expect(values[112]).to eq(1)
    obs[110] = 0
    expect(wassat_fault_windows(10,100,events,obs,ends,i64[3],i8[115])).to eq(0)

spec_summary
