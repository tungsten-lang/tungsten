# runtime/b_reflect — Proxy (all traps, the main invariants) and Reflect.
# (Ported from blade/js/b_reflect.w.)
#
# A JS:Proxy is an exotic object (kind KIND_EXOTIC): every internal method is a trap.
# Its target may be a JS array, so the target is reached through the j* functions.

in JS

+ Proxy < JS:Base
  rw :target, :handler, :is_callable, :is_ctor

  -> new(@shape, @target, @handler)
    @ext = nil
    # [[Call]] and [[Construct]] exist from creation on (a revoked target keeps them)
    @is_callable = js_callable?(@target)
    @is_ctor = @is_callable && js_is_constructor?(@target)
    jsr_set_kind(wvalue_bits(self) ## i64, KIND_EXOTIC)

  -> proxy?
    true

  -> callable?
    @is_callable

  -> constructor?
    @is_ctor

  -> proxy_target
    @target

  -> check
    js_throw_type("Proxy has already been revoked. No more operations are allowed to be performed on it") if @handler == nil
    nil

  -> trap(name)
    check()
    t = jget(@handler, name)
    return nil if js_nullish?(t)
    js_throw_type("'" + name + "' property of a Proxy's handler should be callable") if !js_callable?(t)
    t

  -> get_prototype_of
    check()
    tgt = @target
    h = @handler
    t = trap("getPrototypeOf")
    return jget_prototype_of(tgt) if t == nil
    p = js_call_arr(t, h, [tgt])
    js_throw_type("Proxy handler's 'getPrototypeOf' trap should either return an object or null") if !(js_object?(p) || p == JS_NULL)
    if !jextensible?(tgt)
      js_throw_type("Proxy's 'getPrototypeOf' trap for a non-extensible target should return the same value as the target's prototype") if p != jget_prototype_of(tgt)
    p

  -> proto
    p = get_prototype_of
    p == JS_NULL ? nil : p

  -> set_prototype_of(p)
    p = JS_NULL if p == nil
    check()
    tgt = @target
    h = @handler
    t = trap("setPrototypeOf")
    return jset_prototype_of(tgt, p) if t == nil
    ok = js_to_boolean(js_call_arr(t, h, [tgt, p]))
    return false if !ok
    if !jextensible?(tgt)
      js_throw_type("Proxy 'setPrototypeOf' trap returned true when its target is non-extensible and the new prototype value is not the same as the current prototype value. It should have returned false") if p != jget_prototype_of(tgt)
    true

  -> is_extensible?
    check()
    tgt = @target
    h = @handler
    t = trap("isExtensible")
    return jextensible?(tgt) if t == nil
    v = js_to_boolean(js_call_arr(t, h, [tgt]))
    js_throw_type("Proxy object's 'isExtensible' trap returned " + (v ? "true" : "false") + " when the target is " + (v ? "non-extensible" : "extensible") + ". It should have returned " + (v ? "false" : "true")) if v != jextensible?(tgt)
    v

  -> prevent_extensions
    check()
    tgt = @target
    h = @handler
    t = trap("preventExtensions")
    return jprevent_extensions(tgt) if t == nil
    v = js_to_boolean(js_call_arr(t, h, [tgt]))
    js_throw_type("Proxy's 'preventExtensions' trap returned true even though its target is extensible. It should have returned false") if v && jextensible?(tgt)
    v

  -> get_own_property(k)
    check()
    tgt = @target
    h = @handler
    t = trap("getOwnPropertyDescriptor")
    return jget_own_property(tgt, k) if t == nil
    res = js_call_arr(t, h, [tgt, k])
    js_throw_type("result of 'getOwnPropertyDescriptor' call should either be an Object or undefined") if res != nil && !js_object?(res)
    td = jget_own_property(tgt, k)
    if res == nil
      return nil if td == nil
      js_throw_type("When the result of 'getOwnPropertyDescriptor' is undefined the target must be configurable") if td.configurable == false
      js_throw_type("When 'getOwnPropertyDescriptor' returns undefined, the 'target' of a Proxy should be extensible") if !jextensible?(tgt)
      return nil
    ext = jextensible?(tgt)
    d = js_to_desc(res)
    d.configurable = false if d.configurable == nil
    d.enumerable = false if d.enumerable == nil
    if !d.accessor?
      d.has_value = true
      d.writable = false if d.writable == nil
    js_throw_type("Result from 'getOwnPropertyDescriptor' fails the IsCompatiblePropertyDescriptor test") if !js_desc_compatible?(ext, d, td)
    if d.configurable == false
      js_throw_type("Result from 'getOwnPropertyDescriptor' can't be non-configurable when the 'target' doesn't have it as an own property or if it is a configurable own property on 'target'") if td == nil || td.configurable == true
      if d.writable == false && td.writable == true
        js_throw_type("Result from 'getOwnPropertyDescriptor' can't be non-configurable and writable when the target's property is non-configurable and non-writable")
    d

  -> define_own_property(k, desc)
    check()
    tgt = @target
    h = @handler
    t = trap("defineProperty")
    return jdefine_own_property(tgt, k, desc) if t == nil
    ok = js_to_boolean(js_call_arr(t, h, [tgt, k, js_from_partial_desc(desc)]))
    return false if !ok
    td = jget_own_property(tgt, k)
    if td == nil
      js_throw_type("Proxy's 'defineProperty' trap returned true even though getOwnPropertyDescriptor of the Proxy's target returned undefined and the target is non-extensible") if !jextensible?(tgt)
      js_throw_type("Proxy's 'defineProperty' trap returned true for a non-configurable field even though getOwnPropertyDescriptor of the Proxy's target returned undefined") if desc.configurable == false
    else
      js_throw_type("Proxy's 'defineProperty' trap did not define a property on its target that is compatible with the trap's input descriptor") if !js_desc_compatible?(jextensible?(tgt), desc, td)
      js_throw_type("Proxy's 'defineProperty' trap returned true for a non-configurable field even though getOwnPropertyDescriptor of the Proxy's target returned undefined") if desc.configurable == false && td.configurable == true
      if !td.accessor? && td.configurable == false && td.writable == true
        js_throw_type("Proxy's 'defineProperty' trap returned true for a non-configurable non-writable field even though the target's field is writable") if desc.writable == false
    true

  -> define(k, v, flags = ATTR_DEFAULT)
    define_own_property(k, JS:PropDesc.data(v, flags))
    v

  -> has_own?(k)
    get_own_property(k) != nil

  -> has_own_slot?(k)
    true

  -> get_own(k)
    d = get_own_property(k)
    return JS_HOLE if d == nil
    d.accessor? ? nil : d.value

  -> has_property?(k)
    check()
    tgt = @target
    h = @handler
    t = trap("has")
    return jhas_property?(tgt, k) if t == nil
    v = js_to_boolean(js_call(t, h, 2, tgt, k, nil, nil, JS_NO_ARGS))
    if !v
      if tgt.is_a?(JS:Object) && !tgt.shape.dict
        sl = tgt.shape.slot_of(k)
        return false if sl < 0
        if (tgt.shape.attrs_of(k) & ATTR_C) != 0 && !tgt.shape.nonext
          return false
      td = jget_own_property(tgt, k)
      if td != nil
        js_throw_type("Proxy 'has' must return 'true' for non-configurable properties") if td.configurable == false
        js_throw_type("Proxy 'has' must return 'true' for a non-extensible 'target' object with a configurable property") if !jextensible?(tgt)
    v

  -> get(k, receiver = JS_HOLE)
    receiver = self if receiver == JS_HOLE
    check()
    tgt = @target
    h = @handler
    t = trap("get")
    return jget(tgt, k, receiver) if t == nil
    v = js_call(t, h, 3, tgt, k, js_dec_recv(receiver), nil, JS_NO_ARGS)
    if tgt.is_a?(JS:Object) && !tgt.shape.dict
      sl = tgt.shape.slot_of(k)
      return v if sl < 0 || (tgt.shape.attrs_of(k) & ATTR_C) != 0
    td = jget_own_property(tgt, k)
    if td != nil && td.configurable == false
      if !td.accessor? && td.writable == false
        js_throw_type("Proxy handler's 'get' result of a non-configurable and non-writable property should be the same value as the target's property") if !js_same_value(v, td.value)
      if td.accessor? && td.getter == nil
        js_throw_type("Proxy handler's 'get' result of a non-configurable accessor property without a getter should be undefined") if v != nil
    v

  -> set(k, v, receiver = JS_HOLE)
    receiver = self if receiver == JS_HOLE
    check()
    tgt = @target
    h = @handler
    t = trap("set")
    return jset(tgt, k, v, receiver) if t == nil
    ok = js_to_boolean(js_call(t, h, 4, tgt, k, v, js_dec_recv(receiver), JS_NO_ARGS))
    return false if !ok
    if tgt.is_a?(JS:Object) && !tgt.shape.dict
      sl = tgt.shape.slot_of(k)
      return true if sl < 0 || (tgt.shape.attrs_of(k) & ATTR_C) != 0
    td = jget_own_property(tgt, k)
    if td != nil && td.configurable == false
      if !td.accessor? && td.writable == false
        js_throw_type("Proxy handler's 'set' on a non-configurable and non-writable property on 'target' should either return false or be the same value already on the 'target'") if !js_same_value(v, td.value)
      if td.accessor? && td.setter == nil
        js_throw_type("Proxy handler's 'set' method on a non-configurable accessor property without a setter should return false")
    true

  -> put_own(k, v)
    set(k, v, self)

  -> delete_own(k)
    check()
    tgt = @target
    h = @handler
    t = trap("deleteProperty")
    return jdelete(tgt, k) if t == nil
    ok = js_to_boolean(js_call(t, h, 2, tgt, k, nil, nil, JS_NO_ARGS))
    return false if !ok
    if tgt.is_a?(JS:Object) && !tgt.shape.dict
      sl = tgt.shape.slot_of(k)
      return true if sl < 0
      return true if (tgt.shape.attrs_of(k) & ATTR_C) != 0 && !tgt.shape.nonext
    td = jget_own_property(tgt, k)
    if td != nil
      js_throw_type("Proxy handler's 'deleteProperty' method should return false when the target's property is not configurable") if td.configurable == false
      js_throw_type("Proxy handler's 'deleteProperty' method should return false when the target has property and is not extensible") if !jextensible?(tgt)
    true

  -> own_keys
    check()
    tgt = @target
    h = @handler
    t = trap("ownKeys")
    return jown_keys(tgt) if t == nil
    res = js_call(t, h, 1, tgt, nil, nil, nil, JS_NO_ARGS)
    js_throw_type("Proxy handler's 'ownKeys' method must return an object") if !js_object?(res)
    keys = []
    lst = js_list_from_array_like(res)
    i = 0
    while i < lst.size
      k = lst[i]
      js_throw_type("Proxy handler's 'ownKeys' method must return an array-like object containing only Strings and Symbols") if !(js_string?(k) || k.is_a?(JS:Symbol))
      js_throw_type("Proxy handler's 'ownKeys' trap result must not contain any duplicate names") if keys.include?(k)
      keys.push(k)
      i += 1
    ext = jextensible?(tgt)
    tk = jown_keys(tgt)
    i = 0
    while i < tk.size
      k = tk[i]
      d = jget_own_property(tgt, k)
      if (d != nil && d.configurable == false) || !ext
        js_throw_type("Proxy object's 'target' has the non-configurable property '" + js_to_display(js_key_display(k)) + "' that was not in the result from the 'ownKeys' trap") if !keys.include?(k)
      i += 1
    if !ext
      i = 0
      while i < keys.size
        js_throw_type("Proxy handler's 'ownKeys' method returned a key that was not present in its non-extensible target") if !tk.include?(keys[i])
        i += 1
    keys

  -> enumerable?(k)
    d = get_own_property(k)
    d != nil && d.enumerable == true

  -> accessor?(k)
    false

  -> attr(k)
    d = get_own_property(k)
    return ATTR_DEFAULT if d == nil
    d.flags | (d.accessor? ? ATTR_ACCESSOR : 0)

  -> call_obj(this, args)
    check()
    tgt = @target
    h = @handler
    t = trap("apply")
    return js_call_arr(tgt, this, args) if t == nil
    js_call_arr(t, h, [tgt, this, js_realm().adopt_array(args.dup)])

  -> construct(args, nt)
    check()
    tgt = @target
    h = @handler
    t = trap("construct")
    return js_construct(tgt, args, nt) if t == nil
    o = js_call_arr(t, h, [tgt, js_realm().adopt_array(args.dup), nt])
    js_throw_type("Result from Proxy handler's 'construct' method should be an object") if !js_object?(o)
    o

# IsCompatiblePropertyDescriptor (§10.1.6.2): would ValidateAndApplyPropertyDescriptor
# accept desc over current (nil: absent) on an object with this extensibility?
-> js_desc_compatible?(ext, desc, cur)
  return ext if cur == nil
  if cur.configurable == false
    return false if desc.configurable == true
    return false if desc.enumerable != nil && desc.enumerable != cur.enumerable
    if desc.accessor? || desc.data?
      return false if desc.accessor? != cur.accessor?
    if cur.accessor?
      return false if desc.has_get && desc.getter != cur.getter
      return false if desc.has_set && desc.setter != cur.setter
    elsif cur.writable == false
      return false if desc.writable == true
      return false if desc.has_value && !js_same_value(desc.value, cur.value)
  true

-> js_from_partial_desc(d)
  o = js_realm().new_object
  o.put_own("value", d.value) if d.has_value
  o.put_own("writable", d.writable) if d.writable != nil
  o.put_own("get", d.getter) if d.has_get
  o.put_own("set", d.setter) if d.has_set
  o.put_own("enumerable", d.enumerable) if d.enumerable != nil
  o.put_own("configurable", d.configurable) if d.configurable != nil
  o

# Proxies own no properties; they share one root shape with a null prototype.
JS_PROXY_SHAPE = [nil]

-> js_proxy_create(target, handler, nt)
  js_throw_type("calling Proxy constructor without new is invalid") if nt == nil
  js_throw_type("A Proxy's 'target' should be an Object") if !js_object?(target)
  js_throw_type("A Proxy's 'handler' should be an Object") if !js_object?(handler)
  JS_PROXY_SHAPE[0] = js_root_shape(nil, 0, 4) if JS_PROXY_SHAPE[0] == nil
  JS:Proxy.new(JS_PROXY_SHAPE[0], target, handler)

-> js_proxy_revocable(target, handler)
  r = js_realm()
  p = js_proxy_create(target, handler, true)
  res = r.new_object
  res.put_own("proxy", p)
  rv = js_keep(r.native("", 0, ->(this, args, nt) js_proxy_revoke(p)), [p])
  res.put_own("revoke", rv)
  res

-> js_proxy_revoke(p)
  p.handler = nil
  p.target = nil
  nil

js_install(->(r) js_install_reflect(r))

-> js_install_reflect(r)
  pc = r.native("Proxy", 2, ->(this, args, nt) js_proxy_create(js_arg(args, 0), js_arg(args, 1), nt), true)
  r.global.define("Proxy", pc, BUILTIN_ATTRS)
  r.method(pc, "revocable", 2, ->(this, args, nt) js_proxy_revocable(js_arg(args, 0), js_arg(args, 1)))
  rf = js_new_object(r.object_proto)
  r.global.define("Reflect", rf, BUILTIN_ATTRS)
  rf.define(SYM_TO_STRING_TAG, "Reflect", ATTR_C)
  r.method(rf, "apply", 3, ->(this, args, nt) js_reflect_apply(args))
  r.method(rf, "construct", 2, ->(this, args, nt) js_reflect_construct(args))
  r.method(rf, "defineProperty", 3, ->(this, args, nt) js_reflect_define(js_arg(args, 0), js_arg(args, 1), js_arg(args, 2)))
  r.method(rf, "deleteProperty", 2, ->(this, args, nt) js_reflect_delete(js_arg(args, 0), js_arg(args, 1)))
  r.method(rf, "get", 2, ->(this, args, nt) js_reflect_get(args))
  r.method(rf, "getOwnPropertyDescriptor", 2, ->(this, args, nt) js_reflect_gopd(js_arg(args, 0), js_arg(args, 1)))
  r.method(rf, "getPrototypeOf", 1, ->(this, args, nt) jget_prototype_of(js_req_obj(js_arg(args, 0), "Reflect.getPrototypeOf")))
  r.method(rf, "has", 2, ->(this, args, nt) js_reflect_has(js_arg(args, 0), js_arg(args, 1)))
  r.method(rf, "isExtensible", 1, ->(this, args, nt) jextensible?(js_req_obj(js_arg(args, 0), "Reflect.isExtensible")))
  r.method(rf, "ownKeys", 1, ->(this, args, nt) r.adopt_array(jown_keys(js_req_obj(js_arg(args, 0), "Reflect.ownKeys")).dup))
  r.method(rf, "preventExtensions", 1, ->(this, args, nt) jprevent_extensions(js_req_obj(js_arg(args, 0), "Reflect.preventExtensions")))
  r.method(rf, "set", 3, ->(this, args, nt) js_reflect_set(args))
  r.method(rf, "setPrototypeOf", 2, ->(this, args, nt) js_reflect_set_proto(js_arg(args, 0), js_arg(args, 1)))
  nil

-> js_reflect_apply(args)
  fn = js_arg(args, 0)
  js_throw_type("Reflect.apply requires the first argument be a function") if !js_callable?(fn)
  js_call_arr(fn, js_arg(args, 1), js_list_from_array_like(js_req_obj(js_arg(args, 2), "Reflect.apply")))

-> js_reflect_define(o, k, d)
  js_req_obj(o, "Reflect.defineProperty")
  key = js_to_property_key(k)
  jdefine_own_property(o, key, js_to_desc(d))

-> js_reflect_delete(o, k)
  js_req_obj(o, "Reflect.deleteProperty")
  jdelete(o, js_to_property_key(k))

-> js_reflect_get(args)
  o = js_req_obj(js_arg(args, 0), "Reflect.get")
  key = js_to_property_key(js_arg(args, 1))
  jget(o, key, args.size > 2 ? js_enc_recv(args[2]) : o)

-> js_reflect_gopd(o, k)
  js_req_obj(o, "Reflect.getOwnPropertyDescriptor")
  js_from_desc(jget_own_property(o, js_to_property_key(k)))

-> js_reflect_has(o, k)
  js_req_obj(o, "Reflect.has")
  jhas_property?(o, js_to_property_key(k))

-> js_reflect_set(args)
  o = js_req_obj(js_arg(args, 0), "Reflect.set")
  key = js_to_property_key(js_arg(args, 1))
  jset(o, key, js_arg(args, 2), args.size > 3 ? js_enc_recv(args[3]) : o)

-> js_reflect_construct(args)
  t = js_arg(args, 0)
  js_throw_type("Reflect.construct requires the first argument be a constructor") if !js_is_constructor?(t)
  nt = args.size > 2 ? args[2] : t
  js_throw_type("Reflect.construct requires the third argument be a constructor if present") if !js_is_constructor?(nt)
  js_construct(t, js_list_from_array_like(js_req_obj(js_arg(args, 1), "Reflect.construct")), nt)

-> js_reflect_set_proto(o, p)
  js_req_obj(o, "Reflect.setPrototypeOf")
  js_throw_type("Reflect.setPrototypeOf requires the second argument be either an object or null") if !(js_object?(p) || p == JS_NULL)
  jset_prototype_of(o, p)
