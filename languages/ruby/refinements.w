# A refinement belongs to a module, but activation belongs to a lexical
# scope. Capture the set of refined targets at using. Reopening one of
# those refinements updates its methods without activating new targets.
+ RbRefinements
  -> new(@vm, @klass)

  -> define(owner, args, block, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    @vm.raise_exc("ArgumentError", "no block given") if block == nil
    target = args[0]
    if !target.is_a?(RbModule)
      @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(target).name + " (expected Class or Module)")
    @vm.raise_exc("FrozenError", "can't modify frozen module") if owner.frozen
    ref = owner.refinement_for(target)
    if ref == nil
      ref = RbModule.new("#<refinement:" + target.name + "@" + owner.name + ">")
      ref.display_name = ref.name
      ref.module_class = @klass
      ref.refined_type = target
      ref.refiner = owner
      owner.refinements.push(ref)
    scope = RbEnv.new(block.env, ref, block.env.block, block.def_frame_id, block.env.cref, ref)
    # Methods inside refine also see later refinements of this owner.
    scope.activated = [owner] + activate(block.activated, owner)
    @vm.bind_params(block.params, [], RB_EMPTY_KW, nil, scope, block.env)
    @vm.eval_stmts(block.body, scope)
    ref

  -> activate(current, owner)
    active = []
    owner.ancestors().each ->(mod)
      mod.refinements.each ->(ref) active.push(ref) if !active.include?(ref)
    if current != nil
      current.each ->(ref) active.push(ref) if !active.include?(ref)
    active

  -> using_module(recv, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    if env.vars.has_key?("__super_owner__") || (recv.is_a?(RbObject) && env.self_obj != recv)
      @vm.raise_exc("RuntimeError", "Module#using is not permitted in methods")
    owner = args[0]
    if !owner.is_a?(RbModule) || owner.is_a?(RbClass)
      @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(owner).name + " (expected Module)")
    env.activated = activate(env.activated, owner)
    recv

  -> used(env)
    refs = []
    if env.activated != nil
      env.activated.each ->(entry)
        additions = entry.refined_type == nil ? entry.refinements : [entry]
        additions.each ->(ref) refs.push(ref) if !refs.include?(ref)
    refs

  -> used_modules(env)
    out = []
    if env.activated != nil
      used(env).each ->(ref) out.push(ref.refiner) if !out.include?(ref.refiner)
    out

  # For each ancestor the last activated refinement wins. A normal
  # subclass override beats a refinement of its superclass.
  -> find(root, name, active)
    chain = root.ancestors()
    i = 0
    while i < chain.size
      j = 0
      while j < active.size
        ref = active[j]
        ref = ref.refinement_for(chain[i]) if ref.refined_type == nil
        if ref != nil && ref.refined_type == chain[i]
          method = ref.methods[name]
          return method if method != nil
        j += 1
      return nil if chain[i].methods.has_key?(name)
      i += 1
    nil
