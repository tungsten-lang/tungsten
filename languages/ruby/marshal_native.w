# Representation-specific parts of Marshal. The wire format and object
# tables live in stdlib/marshal.rb. These access slots that guest code
# cannot see through ordinary instance_variables and public accessors.
+ RbMarshalNative
  -> new(@vm)

  -> install
    mod = RbModule.new("MarshalNative")
    register(mod, "exception_message", 1)
    register(mod, "restore_cause", 2)
    register(mod, "restore_time", 3)
    mod

  -> register(mod, name, arity)
    fn = ->(receiver, args, keywords, block)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != arity
      if name == "restore_time"
        restore_time(args[0], args[1], args[2])
      else
        exc = args[0]
        @vm.raise_exc("TypeError", "exception expected") if !exc.is_a?(RbException)
        if name == "restore_cause"
          @vm.check_ivar_write(exc)
          @vm.errors.attach(exc, args[1])
        elsif exc.ivars.has_key?("__message__")
          exc.ivars["__message__"]
        else
          RbString.new(exc.message)
    @vm.singleton_class_of(mod).methods[name] = RbMethod.new(name, [], nil, nil, mod, fn)

  -> dump_time(t)
    utc = RbTimeValue.new(t.seconds, [0, "UTC", true])
    parts = utc.parts
    year = parts[0] - 1900
    @vm.raise_exc("RangeError", "year out of marshal range") if year < 0 || year > 65535
    date = 0x80000000 | (year << 14) | ((parts[1] - 1) << 10) | (parts[2] << 5) | parts[3]
    date |= 0x40000000 if t.utc
    clock_bits = (parts[4] << 26) | (parts[5] << 20) | (t.nanos() / 1000)
    bytes = StringBuffer()
    for_word = [date, clock_bits]
    for_word.each ->(word)
      4.times ->(i) bytes << rb_byte_string((word >> (8 * i)) & 255)
    RbString.new(bytes.to_s, RB_ENC_BINARY)

  -> restore_time(cls, raw, attrs)
    if !cls.is_a?(RbClass) || !cls.subclass_of?(@vm.c_time) || !attrs.is_a?(RbHash)
      @vm.raise_exc("TypeError", "invalid Time data")
    bytes = @vm.require_string(raw, @vm.top_env).data
    @vm.raise_exc("TypeError", "marshaled time format differ") if bytes.size != 8
    date = 0
    clock_bits = 0
    4.times ->(i)
      date |= bytes.byte_at(i) << (8 * i)
      clock_bits |= bytes.byte_at(4 + i) << (8 * i)
    utc = (date & 0xc0000000) == 0xc0000000
    if (date & 0x80000000) == 0
      whole = date
      micros = clock_bits
    else
      year = 1900 + ((date >> 14) & 65535)
      month = ((date >> 10) & 15) + 1
      day = (date >> 5) & 31
      whole = Instant.__civil_to_days(year, month, day) * 86400
      whole += (date & 31) * 3600 + (clock_bits >> 26) * 60 + ((clock_bits >> 20) & 63)
      micros = clock_bits & 0xfffff
    num = attrs.get(RbSym.new("nano_num"))
    den = attrs.get(RbSym.new("nano_den"))
    extra = 0
    if num.is_a?(Integer) && den.is_a?(Integer) && den > 0
      extra = RbRational.new(num, den * 1000000000)
    offset = attrs.get(RbSym.new("offset"))
    zone = attrs.get(RbSym.new("zone"))
    info = @vm.clock.zone_info(nil, @vm.top_env, whole)
    if utc
      info = [0, "UTC", true]
    elsif offset.is_a?(Integer) && offset > -86400 && offset < 86400
      if zone.is_a?(RbString) && @vm.lookup_method_on(cls, "find_timezone") != nil
        resolved = @vm.call_method(cls, "find_timezone", [zone], RB_EMPTY_KW, nil, @vm.top_env)
        info = [offset, resolved == nil ? zone.data : resolved, false]
      else
        info = [offset, zone.is_a?(RbString) ? zone.data : nil, false]
    secs = RbRational.new(whole * 1000000 + micros, 1000000)
    @vm.clock.make(cls, rb_num_add(secs, extra), info)
