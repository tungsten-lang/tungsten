# The physical state advances by six 1/1800 s steps per 30 fps film
# frame. A seek replays the simulation, including the initial conditions.
CELLS = 192 * 116 * 156
DROPS = 190 * 39 * 154 * 4
SEED_FRAME = 1050
MARKERS = metal_buffer(DEVICE, DROPS * 16)
MOMENTUM = metal_buffer(DEVICE, DROPS * 16)
BINS = metal_buffer(DEVICE, CELLS * 16)
GRID = metal_buffer(DEVICE, CELLS * 16)
DISTANCE = metal_buffer(DEVICE, CELLS * 4)
DIAGONAL = metal_buffer(DEVICE, CELLS * 16)
SHEAR = metal_buffer(DEVICE, CELLS * 16)
NORMALS = metal_buffer(DEVICE, CELLS * 16)
TRIAL = metal_buffer(DEVICE, CELLS * 16)
FACES = metal_buffer(DEVICE, CELLS * 16)
EQUATIONS = metal_buffer(DEVICE, CELLS * 16)
PRESSURE = metal_buffer(DEVICE, CELLS * 4)
RELAX = metal_buffer(DEVICE, CELLS * 4)
CLEAN = metal_buffer(DEVICE, CELLS * 16)
PIC = metal_buffer(DEVICE, CELLS * 16)
CHANGE = metal_buffer(DEVICE, CELLS * 16)
FIELD = metal_buffer(DEVICE, CELLS * 4)
GAUGE = metal_buffer(DEVICE, 8300)
MOMENT = metal_buffer(DEVICE, 16)
NODES = 48 * 40 * 14
POCKETS = NODES * 16
PUFFS = NODES * 32
AIR_SIZE = 128 * 116 * 104
DIE_A = metal_buffer(DEVICE, NODES * 16)
DIE_B = metal_buffer(DEVICE, NODES * 16)
SITES = metal_buffer(DEVICE, NODES * 16)
PATCHES = metal_buffer(DEVICE, DROPS * 4)
ENERGY = metal_buffer(DEVICE, CELLS * 16)
DIFFUSION = metal_buffer(DEVICE, CELLS * 4)
EXCHANGE = metal_buffer(DEVICE, NODES * 16)
CONDENSED = metal_buffer(DEVICE, CELLS * 4)
PUSH_A = metal_buffer(DEVICE, CELLS * 16)
PUSH_B = metal_buffer(DEVICE, CELLS * 16)
MAX_EVENTS = 131072
# Shared append-only flight history. TOTAL[6] is the allocation cursor,
# TOTAL[7] its snapshot before each step. A full pool invalidates the take.
LANES = MAX_EVENTS
FLIGHT_BYTES = 160
BUBBLES = metal_buffer(DEVICE, (POCKETS + 2*LANES) * 64)
EVENTS = metal_buffer(DEVICE, MAX_EVENTS * 96)
# TOTAL[8] counts active sweeps, TOTAL[9] counts binary contacts.
# TOTAL[10] counts film samples. TOTAL[11] flags missing substrate.
# TOTAL[12] is the number of stains, [13] its read frontier, [14] the burn records.
# [15] film frontier, [16] detached pieces, [17] flake trajectory samples.
# [18] global material mesh cursor. Tessellation depends on footprint area.
TOTAL = metal_buffer(DEVICE, 76)
MESH = metal_buffer(DEVICE, MAX_EVENTS * 112)
CHIP_SHAPE = metal_buffer(DEVICE, MAX_EVENTS * 16)
SAMPLE_LIMIT = MAX_EVENTS * 16
CRUST = metal_buffer(DEVICE, MAX_EVENTS * 16)
FLAKES = metal_buffer(DEVICE, MAX_EVENTS * 128)
DEBRIS = metal_buffer(DEVICE, SAMPLE_LIMIT * 128)
CHIP_STATS = metal_buffer(DEVICE, 256 * 32)
STAIN = metal_buffer(DEVICE, MAX_EVENTS * 80)
COVERED = metal_buffer(DEVICE, MAX_EVENTS * 4)
COATING = metal_buffer(DEVICE, MAX_EVENTS * 16)
SMOKE = metal_buffer(DEVICE, MAX_EVENTS * 48)
BURNS = metal_buffer(DEVICE, MAX_EVENTS * 128)
ASH_STATS = metal_buffer(DEVICE, 256 * 48)
FILMS = metal_buffer(DEVICE, MAX_EVENTS * 128)
DEBITS = metal_buffer(DEVICE, NODES * 4)
SWEEPS = metal_buffer(DEVICE, LANES * 64)
PARTNERS = metal_buffer(DEVICE, LANES * 8)
ENCOUNTERS = metal_buffer(DEVICE, LANES * 128)
FLIGHTS = metal_buffer(DEVICE, LANES * FLIGHT_BYTES)
TRADE = metal_buffer(DEVICE, CELLS * 8)
RAIN_STATS = metal_buffer(DEVICE, 256 * 16)
WAVE_SIZE = 2048 * 2048
WAVES = metal_buffer(DEVICE, WAVE_SIZE * 4)
CLOUD = metal_buffer(DEVICE, (PUFFS + MAX_EVENTS) * 48)
AIR = metal_buffer(DEVICE, AIR_SIZE * 16)
LEDGER = metal_buffer(DEVICE, NODES * 48)
BALANCE = metal_buffer(DEVICE, 256 * 5 * 16)
TILES = metal_buffer(DEVICE, 120 * 68 * 256 * 4)
PUMPS = {}


-> prepare_tank(program)
  ["clearFlights","resetSweeps","predictSpray","pairSpray","collideSpray","clearTrade","advanceRain","fireDeposits","flyFlakes","weighFlakes","coolPatches","carrySmoke","scatterSmoke","weighAsh","weighRain","clearWaves","waterRings","initialiseHeat","resetHeat","contacts","conduct","diffuseBlood","receiveHeat","nucleate","recoil","resolveCaps","relief","clearRelief","clearAir","entrain","steam","scatterMist","weigh","indexBubbles","clearTiles","shearFixture","pour","clearBins","deposit","unpack","strain","forces","stagger","poisson","jacobi","projectFlow","collocate","carry","reconstruct","measure"].each ->(kernel)
    PUMPS[kernel] = metal_pipeline(program,kernel)
  PUMPS["frame"] = -1
  metal_dispatch_n(DESK,PUMPS["initialiseHeat"],[DIE_A,BUBBLES,CLOUD,LEDGER,PUSH_A,TOTAL],CELLS)
  metal_dispatch_n(DESK,PUMPS["clearFlights"],[FLIGHTS,BUBBLES,TOTAL],LANES)
  metal_dispatch_n(DESK,PUMPS["shearFixture"],[GRID,DISTANCE],CELLS)
  metal_dispatch_n(DESK,PUMPS["strain"],[GRID,DIAGONAL,SHEAR,NORMALS],CELLS)
  metal_dispatch_n(DESK,PUMPS["forces"],[GRID,DIAGONAL,SHEAR,NORMALS,DISTANCE,MOMENT,TRIAL,PUSH_A],CELLS)
  probe = 4 * (12 + 28 * 192 + 10 * 192 * 116)
  u0 = metal_buffer_read_f32(GRID,probe)
  u1 = metal_buffer_read_f32(TRIAL,probe)
  mu = metal_buffer_read_f32(DIAGONAL,probe+3)
  << "shear [u0] [u1] [mu]"


-> transfer()
  metal_dispatch_n(DESK, PUMPS["clearBins"], [BINS], CELLS)
  metal_dispatch_n(DESK, PUMPS["deposit"], [MARKERS,MOMENTUM,BINS], DROPS)
  metal_dispatch_n(DESK, PUMPS["unpack"], [BINS,GRID,MOMENT,DISTANCE], CELLS)

-> collide_spray()
  metal_dispatch_n(DESK,PUMPS["resetSweeps"],[TOTAL],1)
  metal_dispatch_n(DESK,PUMPS["predictSpray"],[TOTAL,FLIGHTS,BUBBLES,SWEEPS,MOMENT],LANES)
  metal_dispatch_n(DESK,PUMPS["pairSpray"],[TOTAL,SWEEPS,PARTNERS,GRID,MOMENT],LANES)
  metal_dispatch_n(DESK,PUMPS["collideSpray"],[TOTAL,SWEEPS,PARTNERS,FLIGHTS,BUBBLES,ENCOUNTERS,MOMENT],LANES)

-> integrate(t,jj)
  solid = jj % 2 == 0 ? DIE_A : DIE_B
  warmed = jj % 2 == 0 ? DIE_B : DIE_A
  current = jj % 2 == 0 ? PUSH_A : PUSH_B
  upcoming = jj % 2 == 0 ? PUSH_B : PUSH_A

  metal_buffer_write_f32(MOMENT, 0, t)
  metal_batch_begin(DESK)
  transfer()
  metal_dispatch_n(DESK, PUMPS["strain"], [GRID,DIAGONAL,SHEAR,NORMALS], CELLS)
  metal_dispatch_n(DESK, PUMPS["forces"], [GRID,DIAGONAL,SHEAR,NORMALS,DISTANCE,MOMENT,TRIAL,current], CELLS)
  metal_dispatch_n(DESK, PUMPS["stagger"], [TRIAL,FACES], CELLS)
  metal_dispatch_n(DESK, PUMPS["poisson"], [FACES,EQUATIONS,PRESSURE,current], CELLS)
  j = 0
  while j < 18
    metal_dispatch_n(DESK, PUMPS["jacobi"], [EQUATIONS,PRESSURE,RELAX], CELLS)
    metal_dispatch_n(DESK, PUMPS["jacobi"], [EQUATIONS,RELAX,PRESSURE], CELLS)
    j += 1
  metal_dispatch_n(DESK, PUMPS["projectFlow"], [FACES,PRESSURE,CLEAN], CELLS)
  metal_dispatch_n(DESK, PUMPS["collocate"], [CLEAN,TRIAL,GRID,PIC,CHANGE], CELLS)
  metal_dispatch_n(DESK, PUMPS["carry"], [MARKERS,MOMENTUM,PIC,CHANGE,MOMENT], DROPS)
  # Before the die can reach the bath only the dry solid needs a heat solve.
  if t >= ~38.85
    metal_dispatch_n(DESK,PUMPS["resetHeat"],[ENERGY,SITES,upcoming,CONDENSED],CELLS)
    metal_dispatch_n(DESK,PUMPS["contacts"],[MARKERS,MOMENTUM,MOMENT,ENERGY,SITES,PATCHES],DROPS)
  metal_dispatch_n(DESK,PUMPS["conduct"],[solid,warmed,SITES,EXCHANGE,MOMENT],NODES)
  if t >= ~38.85
    metal_dispatch_n(DESK,PUMPS["diffuseBlood"],[ENERGY,DIFFUSION],CELLS)
    metal_dispatch_n(DESK,PUMPS["nucleate"],[EXCHANGE,GRID,PIC,ENERGY,BUBBLES,CLOUD,LEDGER,upcoming,MOMENT,CONDENSED,EVENTS,TOTAL],NODES)
    metal_dispatch_n(DESK,PUMPS["recoil"],[EVENTS,TOTAL,MOMENT,upcoming],MAX_EVENTS)
    collide_spray()
    metal_dispatch_n(DESK,PUMPS["clearTrade"],[TRADE,TOTAL,DEBITS,COVERED],CELLS)
    metal_dispatch_n(DESK,PUMPS["advanceRain"],[EVENTS,TOTAL,MOMENT,GRID,PIC,ENERGY,FLIGHTS,BUBBLES,TRADE,upcoming,warmed,DEBITS,CLOUD,FILMS,STAIN,COVERED,COATING,MESH],MAX_EVENTS)
    metal_dispatch_n(DESK,PUMPS["fireDeposits"],[STAIN,TOTAL,MOMENT,warmed,DEBITS,COVERED,GRID,BUBBLES,BURNS,SMOKE,FILMS,CRUST,FLAKES,MESH,CHIP_SHAPE],MAX_EVENTS)
    metal_dispatch_n(DESK,PUMPS["flyFlakes"],[FLAKES,TOTAL,MOMENT,GRID,PIC,ENERGY,TRADE,upcoming,BUBBLES,DEBRIS,CHIP_SHAPE],MAX_EVENTS)
    metal_dispatch_n(DESK,PUMPS["coolPatches"],[warmed,DEBITS],NODES)
    metal_dispatch_n(DESK,PUMPS["receiveHeat"],[MARKERS,MOMENTUM,PATCHES,EXCHANGE,ENERGY,DIFFUSION,CONDENSED,TRADE],DROPS)
    metal_dispatch_n(DESK,PUMPS["clearAir"],[AIR],AIR_SIZE)
    metal_dispatch_n(DESK,PUMPS["entrain"],[CLOUD,AIR],PUFFS+MAX_EVENTS)
    metal_dispatch_n(DESK,PUMPS["steam"],[CLOUD,AIR,MOMENT],PUFFS+MAX_EVENTS)
    metal_dispatch_n(DESK,PUMPS["carrySmoke"],[SMOKE,TOTAL,AIR,MOMENT],MAX_EVENTS)
  metal_batch_commit(DESK)


-> measure_tank(f)
  metal_dispatch_n(DESK,PUMPS["measure"],[GRID,EQUATIONS,CLEAN,DIAGONAL,GAUGE,MARKERS,MOMENTUM,PUSH_B],256)
  n = ~0.0
  before = ~0.0
  after = ~0.0
  low = ~100.0
  high = ~0.0
  crest = ~0.0
  speed = ~0.0
  lost = ~0.0
  i = 0
  while i < 2048
    n += metal_buffer_read_f32(GAUGE,i)
    before += metal_buffer_read_f32(GAUGE,i+1)
    after += metal_buffer_read_f32(GAUGE,i+2)
    lost += metal_buffer_read_f32(GAUGE,i+3)
    lo = metal_buffer_read_f32(GAUGE,i+4)
    hi = metal_buffer_read_f32(GAUGE,i+5)
    y = metal_buffer_read_f32(GAUGE,i+6)
    v = metal_buffer_read_f32(GAUGE,i+7)
    low = lo if lo < low
    high = hi if hi > high
    crest = y if y > crest
    speed = v if v > speed
    i += 8
  if f == SEED_FRAME + 1
    << "carreau mPa.s at 0 1 10 100 1000 /s"
    i = 0
    while i < 5
      << metal_buffer_read_f32(GAUGE,2048+i*4)
      i += 1
    << "flow frame cells residual_before_s^-1 residual_after_s^-1 min_mPas max_mPas top_mm peak_mps vapor_g"
  # Close both inventories over grid markers and unresolved flying liquid.
  metal_dispatch_n(DESK,PUMPS["weighRain"],[FLIGHTS,TOTAL,RAIN_STATS,BUBBLES,FILMS],256)
  flying = ~0.0
  flash = ~0.0
  debit = ~0.0
  heat_in_flight = ~0.0
  i = 0
  while i < 1024
    flying += metal_buffer_read_i32(RAIN_STATS,i)
    flash += metal_buffer_read_i32(RAIN_STATS,i+2)
    debit += metal_buffer_read_i32(RAIN_STATS,i+3)
    heat_in_flight += metal_buffer_read_i32(RAIN_STATS,i+1)
    i += 4
  flying = flying / ~10000.0
  heat_in_flight = heat_in_flight / ~1000000000.0
  flash = flash / ~10000.0
  << "wall [f] [flash] [debit] [metal_buffer_read_i32(TOTAL,10)]"
  metal_dispatch_n(DESK,PUMPS["weighAsh"],[STAIN,TOTAL,BURNS,SMOKE,ASH_STATS],256)
  dust = "ash [f]"
  col = 0
  while col < 11
    value = ~0.0
    j = col
    while j < 3072
      value += metal_buffer_read_f32(ASH_STATS,j)
      j += 12
    if col == 10
      value = value / ~10000.0
      lost -= value / ~1000000.0
    dust += " [value]"
    col += 1
  metal_dispatch_n(DESK,PUMPS["weighFlakes"],[FLAKES,TOTAL,CHIP_STATS],256)
  col = 0
  while col < 8
    value = ~0.0
    j = col
    while j < 2048
      value += metal_buffer_read_f32(CHIP_STATS,j)
      j += 8
    dust += " [value]"
    col += 1
  << dust
  lost -= flying / ~1000000.0
  << "rain [f] [flying] [heat_in_flight] [metal_buffer_read_i32(TOTAL,1)] [metal_buffer_read_i32(TOTAL,2)] [metal_buffer_read_i32(TOTAL,3)] [metal_buffer_read_i32(TOTAL,4)] [metal_buffer_read_i32(TOTAL,5)]"
  d1 = Math.sqrt(before / n) / ~0.00152
  d2 = Math.sqrt(after / n) / ~0.00152
  << "flow [f] [n] [d1] [d2] [low] [high] [crest] [speed] [lost]"
  exit 2 if speed > ~10.0
  metal_dispatch_n(DESK,PUMPS["weigh"],[DIE_A,LEDGER,BUBBLES,CLOUD,MOMENTUM,BALANCE],256)
  report = "heat [f]"
  col = 0
  while col < 20
    total = ~0.0
    k = col
    while k < 5120
      a = metal_buffer_read_f32(BALANCE,k)
      if col == 18
        total = a if a > total
      else
        total += a
      k += 20
    total += flash if col == 4 || col == 6
    total += heat_in_flight if col == 15
    report += " [total]"
    col += 1
  << report


-> tank(f)
  target = f > SEED_FRAME ? f : SEED_FRAME
  last = PUMPS["frame"]
  return if target == last
  if last == -1 || last > target
    metal_dispatch_n(DESK,PUMPS["clearFlights"],[FLIGHTS,BUBBLES,TOTAL],LANES)
    metal_dispatch_n(DESK,PUMPS["pour"],[MARKERS,MOMENTUM,PRESSURE],DROPS)
    metal_dispatch_n(DESK,PUMPS["initialiseHeat"],[DIE_A,BUBBLES,CLOUD,LEDGER,PUSH_A,TOTAL],CELLS)
    metal_dispatch_n(DESK,PUMPS["resetHeat"],[ENERGY,SITES,PUSH_B,CONDENSED],CELLS)
    last = SEED_FRAME

  while last < target
    j = 0
    while j < 6
      integrate((last * 6 + j) / ~180.0,j)
      j += 1
    last += 1
    measure_tank(last) if last % 15 == 0 || last == SEED_FRAME + 1 || last == 1499
  metal_buffer_write_f32(MOMENT, 0, target / ~30.0)
  metal_batch_begin(DESK)
  transfer()
  metal_dispatch_n(DESK,PUMPS["reconstruct"],[GRID,FIELD],CELLS)
  metal_batch_commit(DESK)
  PUMPS["frame"] = target

-> project_tank()
  metal_batch_begin(DESK)
  metal_dispatch_n(DESK,PUMPS["clearAir"],[AIR],AIR_SIZE)
  metal_dispatch_n(DESK,PUMPS["scatterMist"],[CLOUD,AIR],PUFFS+MAX_EVENTS)
  metal_dispatch_n(DESK,PUMPS["scatterSmoke"],[SMOKE,TOTAL,AIR],MAX_EVENTS)
  # Condensate has already been returned to the markers. Reuse its
  # integer scratch space for surface reconstruction until resetHeat.
  metal_dispatch_n(DESK,PUMPS["clearRelief"],[CONDENSED],CELLS)
  metal_dispatch_n(DESK,PUMPS["resolveCaps"],[EVENTS,TOTAL,MOMENT,CONDENSED],MAX_EVENTS)
  metal_dispatch_n(DESK,PUMPS["clearWaves"],[WAVES],WAVE_SIZE)
  metal_dispatch_n(DESK,PUMPS["waterRings"],[FLIGHTS,TOTAL,MOMENT,WAVES],LANES)
  metal_dispatch_n(DESK,PUMPS["relief"],[FIELD,CONDENSED],CELLS)
  metal_dispatch_n(DESK,PUMPS["clearTiles"],[TILES],120 * 68)
  metal_dispatch_n(DESK,PUMPS["indexBubbles"],[BUBBLES,TILES,CONTROL],POCKETS + 2*LANES)
  metal_batch_commit(DESK)


-> save_bubbles(name)
  count = metal_buffer_read_i32(TOTAL,0)
  raise "Bubble event buffer exhausted" if count > MAX_EVENTS
  file = BASE + ".build/" + name + ".raw"
  if count == 0
    File.write(file,"")
  else
    File.binwrite(file,metal_buffer_view(EVENTS,8,count*96))
  slots = metal_buffer_read_i32(TOTAL,6)
  raise "Flight history exhausted ([slots] records)" if slots > LANES
  drops = BASE + ".build/" + name + ".rain"
  if slots == 0
    File.write(drops,"")
  else
    File.binwrite(drops,metal_buffer_view(FLIGHTS,8,slots*FLIGHT_BYTES))
  hits = metal_buffer_read_i32(TOTAL,9)
  raise "Collision history exhausted" if hits > LANES
  collisions = BASE + ".build/" + name + ".air"
  if hits == 0
    File.write(collisions,"")
  else
    File.binwrite(collisions,metal_buffer_view(ENCOUNTERS,8,hits*128))
  << "[count] bubble lifetimes recorded"
  << "[hits] midair collisions recorded"
  samples = metal_buffer_read_i32(TOTAL,10)
  raise "Film sample history exhausted" if samples > MAX_EVENTS
  raise "Lost a film on the W" if metal_buffer_read_i32(TOTAL,11) > 0
  films = BASE + ".build/" + name + ".wall"
  if samples == 0
    File.write(films,"")
  else
    File.binwrite(films,metal_buffer_view(FILMS,8,samples*128))
  << "[samples] W film samples recorded"
  coat = BASE + ".build/" + name + ".coat"
  if samples == 0
    File.write(coat,"")
  else
    File.binwrite(coat,metal_buffer_view(COATING,8,samples*16))
  n = metal_buffer_read_i32(TOTAL,14)
  raise "Deposit history exhausted" if n > MAX_EVENTS || metal_buffer_read_i32(TOTAL,12) > MAX_EVENTS
  fire = BASE + ".build/" + name + ".ash"
  if n == 0
    File.write(fire,"")
  else
    File.binwrite(fire,metal_buffer_view(BURNS,8,n*128))
  << "[n] residue samples recorded"
  samples = metal_buffer_read_i32(TOTAL,17)
  raise "Flake history exhausted" if samples > SAMPLE_LIMIT || metal_buffer_read_i32(TOTAL,16) > MAX_EVENTS
  cells = metal_buffer_read_i32(TOTAL,18)
  raise "Material mesh exhausted" if cells > MAX_EVENTS
  for_pair = [[MESH,cells*112,".mesh"],[CRUST,n*16,".crust"],[DEBRIS,samples*128,".flakes"]]
  for_pair.each ->(pair)
    path = BASE + ".build/" + name + pair[2]
    if pair[1] == 0
      File.write(path,"")
    else
      File.binwrite(path,metal_buffer_view(pair[0],8,pair[1]))
  << "[samples] flake samples recorded"
