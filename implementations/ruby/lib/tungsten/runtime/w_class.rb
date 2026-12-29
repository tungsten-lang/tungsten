# frozen_string_literal: true

module Tungsten
  module Runtime
    class WClass
      EMPTY_PARAMS = [].freeze

      # Method names that carry a typed overload anywhere in this process —
      # a cheap dispatch-time gate so calls to untyped names never pay for
      # an overload-table walk. Names are never pruned; the per-class
      # @method_overloads table stays authoritative for actual selection.
      @typed_overload_names = {}
      @hierarchy_epoch = 0

      class << self
        attr_reader :typed_overload_names
        attr_accessor :hierarchy_epoch
      end

      attr_accessor :name, :superclass, :methods, :traits, :version, :class_vars, :method_overloads,
                    :class_methods, :class_method_overloads, :constants, :defining_env, :awaited_superclass,
                    :deprecation

      def initialize(name, superclass = nil)
        @name = name
        @superclass = superclass
        @methods = {}
        @method_overloads = {}
        @class_methods = {}
        @class_method_overloads = {}
        @traits = []
        @version = 0
        @class_vars = {}
        @constants = {}
        @defining_env = nil
      end

      # Class-body constants (`ROWS = [...]` inside `+ Foo`), resolved
      # against this class, its traits, and its superclass chain. Returns
      # Environment::UNDEFINED when no class in the chain defines `name`.
      def lookup_constant(name)
        klass = self
        while klass
          return klass.constants[name] if klass.constants.key?(name)

          klass.traits.each { |trait| return trait.constants[name] if trait.constants.key?(name) }
          klass = klass.superclass
        end
        Tungsten::Environment::UNDEFINED
      end

      def lookup_method(name, argc: nil)
        klass = self
        while klass
          if argc.nil?
            method = klass.methods[name]
            return method if method
          else
            overloads = klass.method_overloads[name]
            if overloads
              method = overloads.reverse_each.find { |candidate| method_accepts_arity?(candidate, argc) }
              return method if method
            end
          end

          klass = klass.superclass
        end
        # Keep the historical name-only fallback for call shapes implemented
        # above ordinary binding (notably implicit construction, where
        # `point.distance(1, 2, 3)` first resolves distance/1 and then wraps
        # the arguments in Point.new). Exact arity always wins across the
        # whole superclass chain before this fallback is considered.
        argc.nil? ? nil : lookup_method(name)
      end

      # Single insertion path for interpreted instance methods, mirroring
      # the self-hosted interpreter's register_instance_method
      # (compiler/lib/interpreter.w): the name map keeps last-definition
      # lookup for callers that carry no argument types; the side table
      # keeps registration order, where same-arity siblings with DIFFERENT
      # declared param types coexist as typed overloads and a same-arity
      # same-param-type redefinition replaces its old slot.
      def define_method(name, method)
        register_overload(name, method, @method_overloads)
        WClass.typed_overload_names[name] = true if method.param_types
        @methods[name] = method
        @version += 1
        WClass.hierarchy_epoch += 1
      end

      def define_class_method(name, method)
        register_overload(name, method, @class_method_overloads)
        WClass.typed_overload_names[name] = true if method.param_types
        @class_methods[name] = method
        @version += 1
        WClass.hierarchy_epoch += 1
      end

      def lookup_class_method(name, argc: nil)
        klass = self
        while klass
          if argc.nil?
            method = klass.class_methods[name]
            return method if method
          else
            overloads = klass.class_method_overloads[name]
            if overloads
              method = overloads.reverse_each.find { |candidate| method_accepts_arity?(candidate, argc) }
              return method if method
            end
          end

          klass = klass.superclass
        end
        argc.nil? ? nil : lookup_class_method(name)
      end

      def include_trait(trait)
        @traits << trait
        changed = false
        trait.methods.each do |mname, method|
          next if @methods.key?(mname)

          register_overload(mname, method)
          @methods[mname] = method
          changed = true
        end
        if changed
          @version += 1
          WClass.hierarchy_epoch += 1
        end
      end

      # The nearest class up the chain carrying overload registrations for
      # `name` — returned when any of them is typed, nil otherwise (the
      # common case; an untyped redefinition shadows ancestors' typed
      # groups the same way the name map does).
      def typed_overloads_for(name)
        klass = self
        while klass
          overloads = klass.method_overloads[name]
          if overloads && !overloads.empty?
            return overloads if overloads.any?(&:param_types)

            return nil
          end
          klass = klass.superclass
        end
        nil
      end

      def to_s = name

      private

      def method_accepts_arity?(method, argc)
        params = method.params || EMPTY_PARAMS
        required = params.count { |param| !param.default }
        required -= 1 if method.splat_index
        return argc >= required if method.splat_index

        max = params.size + (method.block_param ? 1 : 0)
        argc >= required && argc <= max
      end

      def register_overload(name, method, table = @method_overloads)
        overloads = (table[name] ||= [])
        arity = (method.params || EMPTY_PARAMS).size
        index = overloads.index do |m|
          (m.params || EMPTY_PARAMS).size == arity && m.param_types == method.param_types
        end
        if index
          overloads[index] = method
        else
          overloads << method
        end
      end
    end
  end
end
