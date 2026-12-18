# The epoch value is an exact rational number of seconds. Keep the civil
# time zone separate so changing the view cannot change equality or precision.
# Both supported LP64 libc implementations place tm_isdst, tm_gmtoff,
# and tm_zone at offsets 32, 40, and 48. Ask libc about the actual instant
# rather than applying today's offset to a historical date.
-> rb_time_local(timestamp, civil, dst, result) (i64 i64 i64 i64[]) i64
  slot = stack_alloc(64)
  ptr_store_u64(slot, timestamp)
  tm = slot + 8
  ccall_nobox("tzset")
  if civil != 0
    addr = ccall_nobox("gmtime_r", slot, tm) ## i64
    return 0 if addr == 0
    ptr_store_u32(tm + 32, dst)
    instant = ccall_nobox("mktime", tm) ## i64
    return 0 if instant == -1 && (timestamp < -86401 || timestamp > 86400)
    ptr_store_u64(slot, instant)
  address = ccall_nobox("localtime_r", slot, tm) ## i64
  return 0 if address == 0
  result[0] = ptr_load_u64(tm + 40) ## i64
  result[1] = ptr_load_u32(tm + 32) ## i64
  result[2] = ptr_load_u64(slot) ## i64
  name = ptr_load_u64(tm + 48) ## i64
  return 0 if name == 0
  rb_pages_read(name, 0, ccall_nobox("strlen", name) ## i64)

-> rb_time_floor(value)
  value.is_a?(RbRational) ? rb_int_div(value.num, value.den) : value

-> rb_time_round(value)
  return value if !value.is_a?(RbRational)
  sign = value.num < 0 ? -1 : 1
  sign * rb_int_div(value.num.abs * 2 + value.den, value.den * 2)

-> rb_time_digits(n, width)
  str = (n < 0 ? -n : n).to_s
  while str.size < width
    str = "0" + str
  n < 0 ? "-" + str : str

-> rb_time_offset_string(seconds)
  n = seconds < 0 ? -seconds : seconds
  sign = seconds < 0 ? "-" : "+"
  sign + rb_time_digits(n / 3600, 2) + rb_time_digits(n % 3600 / 60, 2)

+ RbTimeValue
  ro :seconds, :whole, :fraction, :zone, :utc, :offset, :days, :parts, :dst, :system

  -> new(@seconds, zone_info)
    @whole = rb_int_div(@seconds.num, @seconds.den)
    @fraction = RbRational.new(@seconds.num - @whole * @seconds.den, @seconds.den)
    @offset = zone_info[0]
    @zone = zone_info[1]
    @utc = zone_info[2]
    @dst = zone_info.size > 3 && zone_info[3]
    @system = zone_info.size > 4 && zone_info[4]
    local = @offset.is_a?(RbRational) ? rb_time_floor(rb_num_add(@seconds, @offset)) : @whole + @offset
    @days = rb_int_div(local, 86400)
    sod = local - @days * 86400
    ymd = Instant.__days_to_civil(@days)
    @parts = [ymd[0], ymd[1], ymd[2], sod / 3600, sod % 3600 / 60, sod % 60]

  -> zone_info
    [@offset, @zone, @utc, @dst, @system]

  -> wday
    rb_int_mod(@days + 4, 7)

  -> yday
    @days - Instant.__civil_to_days(@parts[0], 1, 1) + 1

  -> nanos
    @fraction.num * 1000000000 / @fraction.den

  -> compare(other)
    rb_cmp(@seconds.num * other.seconds.den, other.seconds.num * @seconds.den)

  -> format(show_fraction)
    p = @parts
    date = rb_time_digits(p[0], 4) + "-" + rb_time_digits(p[1], 2) + "-" + rb_time_digits(p[2], 2)
    clock = rb_time_digits(p[3], 2) + ":" + rb_time_digits(p[4], 2) + ":" + rb_time_digits(p[5], 2)
    if show_fraction && @fraction.num != 0
      if 1000000000 % @fraction.den == 0
        digits = rb_time_digits(nanos(), 9)
        while digits.ends_with?("0")
          digits = digits.slice(0, digits.size - 1)
        clock += "." + digits
      else
        clock += " " + @fraction.to_s
    date + " " + clock + " " + (@utc ? "UTC" : rb_time_offset_string(rb_time_round(@offset)))

+ RbClock
  -> new(@vm)
    @native = rb_native_posix?()
    @comparing = {}

  -> install(marshal)
    cls = @vm.c_time
    singleton = @vm.singleton_class_of(cls)
    dump = ->(obj, args, kw, block)
      marshal.dump_time(obj.time_value)
    load = ->(owner, args, kw, block)
      marshal.restore_time(owner, args[0], RbHash.new(@vm))
    register(cls, "_dump", dump, "private")
    register(singleton, "_load", load, "private")
    "now new at local mktime gm utc".split(" ").each ->(name) install_constructor(singleton, name)

  -> register(owner, name, fn, visibility)
    method = RbMethod.new(name, [[:splat, nil]], nil, nil, owner, fn)
    method.visibility = visibility
    owner.methods[name] = method

  -> install_constructor(owner, name)
    fn = ->(klass, args, kw, block)
      construct(klass, name, args, kw, @vm.top_env)
    register(owner, name, fn, "public")

  -> now
    if @native
      ns = rb_wall_clock_ns(0)
      return RbRational.new(ns, 1000000000) if ns != 0
    RbRational.new(Instant.now.millis, 1000)

  -> exact(v, env)
    return v if v.is_a?(RbRational)
    return RbRational.new(v) if v.is_a?(Float) || v.is_a?(Integer)
    if @vm.lookup_method_on(v, "to_r") != nil
      ratio = @vm.call_method(v, "to_r", [], RB_EMPTY_KW, nil, env)
      return ratio if ratio.is_a?(RbRational)
    RbRational.new(@vm.rb_to_int(v, env))

  -> local_zone(secs, civil, dst = -1)
    stamp = rb_time_floor(secs)
    if @native && stamp > -62167219200 && stamp < 253402300800
      result = i64[3]
      name = rb_time_local(stamp, civil ? 1 : 0, dst, result)
      if name != 0
        return [result[0], wvalue_from_bits(name), false, result[1] == 1, true, result[2]]
      return local_zone(stamp, false).slice(0, 5) if civil
    fields = capture("date '+%z %Z'").strip.split(" ")
    [parse_offset(fields[0]), fields.size > 1 ? fields[1] : nil, false, false, true]

  -> validate_offset(off)
    rounded = rb_time_floor(off)
    if rounded >= 86400 || rounded < -86400 || (rounded == -86400 && (!off.is_a?(RbRational) || off.den == 1))
      @vm.raise_exc("ArgumentError", "utc_offset out of range")
    off

  -> custom_zone(zone, value, civil, env)
    method = civil ? "local_to_utc" : "utc_to_local"
    whole = rb_time_floor(value)
    basis = make(@vm.c_time, RbRational.new(whole), [0, "UTC", true])
    other = @vm.call_method(zone, method, [basis], RB_EMPTY_KW, nil, env)
    if other.is_a?(RbObject) && other.time_value != nil
      stamp = other.time_value.whole
      stamp += rb_time_floor(other.time_value.offset) if !civil
    elsif other.is_a?(Integer)
      stamp = other
    else
      stamp = @vm.rb_to_int(@vm.call_method(other, "to_i", [], RB_EMPTY_KW, nil, env), env)
    off = validate_offset(civil ? whole - stamp : stamp - whole)
    dst = false
    if @vm.lookup_method_on(zone, "dst?") != nil
      dst = rb_truthy?(@vm.call_method(zone, "dst?", [basis], RB_EMPTY_KW, nil, env))
    [off, zone, false, dst]

  -> zone_info(zone, env, value = nil, civil = false, klass = nil)
    if zone == nil
      return local_zone(value == nil ? now() : value, civil)
    method = civil ? "local_to_utc" : "utc_to_local"
    if zone.is_a?(RbObject) && @vm.lookup_method_on(zone, method) != nil
      return custom_zone(zone, value, civil, env)
    if !zone.is_a?(RbString) && @vm.lookup_method_on(zone, "to_str") != nil
      zone = @vm.require_string(zone, env)
    if zone.is_a?(RbString)
      s = zone.data
      return [0, "UTC", true] if s == "UTC" || s == "Z" || s == "-00:00" || s == "-0000" || s == "-00"
      if s.size == 1 && "ABCDEFGHIKLMNOPQRSTUVWXY".include?(s)
        index = "ABCDEFGHIKLMNOPQRSTUVWXY".index(s)
        off = (index < 12 ? index + 1 : 11 - index) * 3600
      elsif !s.starts_with?("+") && !s.starts_with?("-") && klass != nil && @vm.lookup_method_on(klass, "find_timezone") != nil
        resolved = @vm.call_method(klass, "find_timezone", [zone], RB_EMPTY_KW, nil, env)
        if resolved == nil || @vm.lookup_method_on(resolved, method) == nil
          @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(resolved).name + " into an exact number")
        return custom_zone(resolved, value, civil, env)
      else
        off = parse_offset(s)
    elsif zone.is_a?(Integer)
      off = zone
    elsif zone.is_a?(RbRational) || zone.is_a?(Float) || @vm.lookup_method_on(zone, "to_r") != nil
      off = exact(zone, env)
      off = off.num if off.den == 1
    elsif @vm.lookup_method_on(zone, "to_int") != nil
      off = @vm.rb_to_int(zone, env)
    else
      @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(zone).name + " into an exact number")
    [validate_offset(off), nil, false]

  -> bad_offset(s)
    @vm.raise_exc("ArgumentError", '"+HH:MM", "-HH:MM", "UTC" or "A".."I","K".."Z" expected for utc_offset: ' + s)

  -> parse_offset(s)
    bad_offset(s) if !(s.starts_with?("+") || s.starts_with?("-"))
    digits = s.slice(1, s.size - 1).split(":").join("")
    bad_offset(s) if digits.size != 2 && digits.size != 4 && digits.size != 6
    if s.include?(":")
      bad_offset(s) if (s.size != 6 && s.size != 9) || s.byte_at(3) != 58 || (s.size == 9 && s.byte_at(6) != 58)
    i = 0
    while i < digits.size
      c = digits.byte_at(i)
      bad_offset(s) if c < 48 || c > 57
      i += 1
    hours = digits.slice(0, 2).to_i
    mins = digits.size >= 4 ? digits.slice(2, 2).to_i : 0
    secs = digits.size >= 6 ? digits.slice(4, 2).to_i : 0
    bad_offset(s) if mins >= 60 || secs >= 60
    (hours * 3600 + mins * 60 + secs) * (s.starts_with?("-") ? -1 : 1)

  -> component(v, i, env)
    if i == 1 && @vm.lookup_method_on(v, "to_str") != nil
      v = @vm.call_method(v, "to_str", [], RB_EMPTY_KW, nil, env)
    if v.is_a?(RbString)
      if i == 1
        names = "jan feb mar apr may jun jul aug sep oct nov dec".split(" ")
        k = names.index(v.data.downcase)
        return k + 1 if k != nil
      return rb_parse_int(v.data, 10)
    @vm.rb_to_int(v, env)

  -> civil(args, micros, env)
    values = [0, 1, 1, 0, 0, 0]
    i = 0
    while i < 6 && i < args.size
      if args[i] != nil || i == 0
        values[i] = component(args[i], i, env)
      i += 1
    month = values[1]; day = values[2]; hour = values[3]; minute = values[4]; sec = values[5]
    if month < 1 || month > 12 || day < 1 || day > 31 || hour < 0 || hour > 24 || minute < 0 || minute > 59 || sec < 0 || sec > 60 || (hour == 24 && (minute != 0 || sec != 0))
      @vm.raise_exc("ArgumentError", "argument out of range")
    whole = Instant.__civil_to_days(values[0], month, day) * 86400 + hour * 3600 + minute * 60
    if micros != nil
      sub = micros.is_a?(RbString) ? rb_parse_int(micros.data, 10) : micros
      usec = exact(sub, env)
      if usec.num < 0 || usec.num >= 1000000 * usec.den
        @vm.raise_exc("ArgumentError", "subsecx out of range")
      return rb_num_add(whole + sec, rb_num_div(usec, 1000000))
    if args.size > 5 && (args[5].is_a?(Float) || args[5].is_a?(RbRational))
      return rb_num_add(whole, exact(args[5], env))
    RbRational.new(whole + sec)

  -> parse_time(input, kw, env)
    if !input.encoding.ascii_compatible?()
      @vm.raise_exc("ArgumentError", "time string should have ASCII compatible encoding")
    pattern = Regex.new('\A([+-]?[0-9]{4,})(?:-([0-9]{2})-([0-9]{2})[T ]([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.([0-9]+))?(?: ?([A-Za-z]+|[+-][0-9:]+))?)?\z')
    match = pattern.match_data(input.data)
    @vm.raise_exc("ArgumentError", "can't parse: " + input.inspect()) if match == nil
    year = rb_parse_int(match[1], 10)
    return [[year], nil] if match[2] == nil
    second = match[6].to_i
    if match[7] != nil
      digits = match[7]
      precision = kw.has_key?("precision") ? kw["precision"] : 9
      count = precision == nil ? -1 : @vm.rb_to_int(precision, env)
      if count != 0
        digits = digits.slice(0, count) if count > 0 && count < digits.size
        second = rb_num_add(second, RbRational.new(rb_parse_int(digits, 10), 10 ** digits.size))
    zone = match[8] == nil ? nil : RbString.new(match[8])
    values = [year, match[2].to_i, match[3].to_i, match[4].to_i, match[5].to_i, second]
    return [values, zone]

  -> make(klass, secs, zone)
    obj = RbObject.new(klass)
    obj.time_value = RbTimeValue.new(secs, zone)
    obj

  -> construct(klass, name, args, kw, env)
    zone = kw["in"]
    if name == "now" || (name == "new" && args.size == 0)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
      stamp = now()
      return make(klass, stamp, zone_info(zone, env, stamp, false, klass))
    if name == "at"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 3
      if args[0].is_a?(RbObject) && args[0].time_value != nil
        @vm.raise_exc("TypeError", "can't convert Time into an exact number") if args.size != 1
        t = args[0].time_value
        return make(klass, t.seconds, zone == nil ? t.zone_info : zone_info(zone, env, t.seconds, false, klass))
      if args[0].is_a?(RbObject) && @vm.lookup_method_on(args[0], "to_int") == nil && !args[0].klass.subclass_of?(@vm.c_numeric)
        @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(args[0]).name + " into an exact number")
      secs = exact(args[0], env)
      if args.size >= 2
        @vm.raise_exc("ArgumentError", "unexpected unit") if args.size == 3 && !args[2].is_a?(RbSym)
        unit = args.size == 3 ? rb_to_s(args[2]) : "usec"
        case unit
        when "millisecond" then scale = 1000
        when "usec", "microsecond" then scale = 1000000
        when "nsec", "nanosecond" then scale = 1000000000
        else
          @vm.raise_exc("ArgumentError", "unexpected unit: " + unit)
        secs = rb_num_add(secs, rb_num_div(exact(args[1], env), scale))
      return make(klass, secs, zone_info(zone, env, secs, false, klass))
    micros = nil
    dst = -1
    if name == "new" && args.size == 1 && args[0].is_a?(RbString)
      parsed = parse_time(args[0], kw, env)
      args = parsed[0]
      zone = parsed[1] if parsed[1] != nil
    if args.size == 10 && name != "new"
      dst = 1 if args[8] == true
      dst = 0 if args[8] == false
      args = [args[5], args[4], args[3], args[2], args[1], args[0]]
    elsif args.size < 1 || args.size > 7
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    elsif args.size == 7
      if name == "new"
        @vm.raise_exc("ArgumentError", "timezone argument given as positional and keyword arguments") if zone != nil
        zone = args[6]
      else
        micros = args[6]
    wall = civil(args, micros, env)
    if name == "utc" || name == "gm"
      info = [0, "UTC", true]
    elsif zone == nil
      info = local_zone(wall, true, dst)
    else
      info = zone_info(zone, env, wall, true, klass)
    delta = info.size > 5 ? rb_time_floor(wall) - info[5] : info[0]
    make(klass, rb_num_sub(wall, delta), info)

  -> zone_value(t)
    t.zone.is_a?(String) ? RbString.new(t.zone, RB_ENC_ASCII) : t.zone

  -> round_time(t, name, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    digits = args.size > 0 ? @vm.rb_to_int(args[0], env) : 0
    @vm.raise_exc("ArgumentError", "negative ndigits given") if digits < 0
    @vm.raise_exc("RangeError", "precision too large") if digits > 1000000
    scale = 10 ** digits
    den = t.seconds.den
    n = t.seconds.num * scale
    if name == "ceil"
      units = -rb_int_div(-n, den)
    elsif name == "floor"
      units = rb_int_div(n, den)
    else
      units = rb_int_div(2 * n + den, 2 * den)
    rounded = RbRational.new(units, scale)
    make(@vm.c_time, rounded, t.zone_info)

  -> reverse_comparison(obj, other, env)
    return nil if other == nil
    id = wvalue_bits(obj) ## int
    return nil if @comparing.has_key?(id) && @comparing[id] == other
    @comparing[id] = other
    begin
      value = @vm.call_method(other, "<=>", [obj], RB_EMPTY_KW, nil, env)
      return nil if value == nil
      return -1 if rb_truthy?(@vm.call_method(value, ">", [0], RB_EMPTY_KW, nil, env))
      return 1 if rb_truthy?(@vm.call_method(value, "<", [0], RB_EMPTY_KW, nil, env))
      return 0
    ensure
      @comparing.delete(id)

  -> dispatch(obj, name, args, env)
    t = obj.time_value
    case name
    when "strftime", "asctime", "ctime", "iso8601", "xmlschema"
      return [true, RbTimeFormat.new(@vm, obj, env).format(name, args)]
    when "year" then return [true, t.parts[0]]
    when "month", "mon" then return [true, t.parts[1]]
    when "day", "mday" then return [true, t.parts[2]]
    when "hour" then return [true, t.parts[3]]
    when "min" then return [true, t.parts[4]]
    when "sec" then return [true, t.parts[5]]
    when "wday" then return [true, t.wday]
    when "yday" then return [true, t.yday]
    when "to_i", "tv_sec" then return [true, t.whole]
    when "to_r" then return [true, t.seconds]
    when "to_f" then return [true, t.seconds.to_f]
    when "subsec" then return [true, t.fraction.num == 0 ? 0 : t.fraction]
    when "nsec", "tv_nsec" then return [true, t.nanos]
    when "usec", "tv_usec" then return [true, t.nanos / 1000]
    when "gmt?", "utc?" then return [true, t.utc]
    when "zone" then return [true, zone_value(t)]
    when "isdst", "dst?" then return [true, t.dst]
    when "round", "ceil", "floor" then return [true, round_time(t, name, args, env)]
    when "to_a"
      p = t.parts
      return [true, [p[5], p[4], p[3], p[2], p[1], p[0], t.wday, t.yday, t.dst, zone_value(t)]]
    when "deconstruct_keys"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      keys = args[0]
      if keys != nil && !keys.is_a?(Array)
        @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(keys).name + " (expected Array or nil)")
      fields = RbHash.new(@vm)
      "year month day yday wday hour min sec subsec dst zone".split(" ").each ->(key)
        sym = RbSym.new(key)
        wanted = keys == nil
        if keys != nil
          keys.each ->(k) wanted = true if rb_eql?(sym, k)
        if wanted
          fields.set(sym, dispatch(obj, key == "dst" ? "dst?" : key, [], env)[1])
      return [true, fields]
    when "gmtoff", "gmt_offset", "utc_offset" then return [true, t.offset]
    when "inspect", "to_s" then return [true, RbString.new(t.format(name == "inspect"), RB_ENC_ASCII)]
    when "sunday?", "monday?", "tuesday?", "wednesday?", "thursday?", "friday?", "saturday?"
      days = "sunday? monday? tuesday? wednesday? thursday? friday? saturday?".split(" ")
      return [true, days[t.wday] == name]
    when "gmtime", "utc", "getutc", "getgm", "localtime", "getlocal"
      local = name == "localtime" || name == "getlocal"
      info = local ? zone_info(args.size > 0 ? args[0] : nil, env, t.seconds, false, obj.klass) : [0, "UTC", true]
      return [true, make(obj.klass, t.seconds, info)] if name.starts_with?("get")
      return [true, obj] if (!local && t.utc) || (local && t.system && args.size == 0)
      @vm.raise_exc("FrozenError", "can't modify frozen Time") if obj.frozen
      obj.time_value = RbTimeValue.new(t.seconds, info)
      return [true, obj]
    when "-", "+", "<=>", "<", ">", ">=", "<="
      other = args[0]
      if other.is_a?(RbObject) && other.time_value != nil
        b = other.time_value
        @vm.raise_exc("TypeError", "time + time?") if name == "+"
        return [true, rb_num_sub(t.seconds, b.seconds).to_f] if name == "-"
        cmp = t.compare(b)
        return [true, cmp] if name == "<=>"
        return [true, cmp < 0] if name == "<"
        return [true, cmp > 0] if name == ">"
        return [true, name == "<=" ? cmp <= 0 : cmp >= 0]
      return [true, reverse_comparison(obj, other, env)] if name == "<=>"
      @vm.raise_exc("ArgumentError", "comparison of Time failed") if name != "+" && name != "-"
      amount = exact(other, env)
      result = name == "+" ? rb_num_add(t.seconds, amount) : rb_num_sub(t.seconds, amount)
      info = t.zone_info
      info = local_zone(result, false) if t.system
      if t.zone.is_a?(RbObject) && @vm.lookup_method_on(t.zone, "utc_to_local") != nil
        info = custom_zone(t.zone, result, false, env)
      return [true, make(@vm.c_time, result, info)]
    else
      return [false, nil]
