# frozen_string_literal: true

module Tungsten
  # Preserve the u8 element type at binary I/O boundaries. Unlike byte
  # literals, typed arrays still have ordinary Array methods and display.
  class TypedArrayValue < Array
  end

  class U8Array < TypedArrayValue
  end

  module Runtime
    # A range slice of an array shares its elements with the array, as in the
    # other engines: what is written to one shows in the other. Reads outnumber
    # writes and most of them happen inside Ruby's own Array methods, so each
    # array keeps its elements itself and a write is copied to the others that
    # show the same position.
    #
    # `SharedArray.slice` extends an array with this module when it is sliced;
    # an array nobody slices stays an ordinary one. The rules for a
    # changing size are the runtime's (core/runtime/arrays.w): an array that
    # shrinks leaves the shared elements where they are, one that grows writes
    # behind its last element, and a slice that grows moves to elements of its
    # own.
    module SharedArray
      STORE = ::Array.instance_method(:[]=)
      private_constant :STORE

      # Where an array's first element lies among the shared ones. A frozen
      # slice is not frozen in Ruby's sense: it still shows what is written to
      # the array it was cut from.
      class Place
        attr_reader :group
        attr_accessor :start, :frozen

        def initialize(group, start, slice: true, frozen: false)
          @group = group
          @start = start
          @slice = slice
          @frozen = frozen
        end

        def slice? = @slice
      end

      # The arrays that share elements, with their places. They are held
      # weakly: a slice nobody uses must not slow down later writes.
      class Group
        def initialize
          @places = ObjectSpace::WeakMap.new
        end

        def add(array, place)
          @places[array] = place
        end

        def remove(array) = @places.delete(array)

        # `count` elements of `array`, from index `from` on, were written.
        def written(array, place, from, count)
          first = place.start + from
          last = first + count
          @places.each do |other, other_place|
            next if other.equal?(array)

            low = [ first, other_place.start ].max
            high = [ last, other_place.start + other.size ].min
            next unless low < high

            STORE.bind_call(other, low - other_place.start, high - low, array[low - place.start, high - low])
          end
        end
      end

      def self.view(array, start, count)
        raise Tungsten::Error, "expected Array" unless array.is_a?(::Array)

        start = start.to_i
        count = count.to_i
        start += array.size if start.negative?
        return if start.negative? || start > array.size || count.negative?

        slice(array, start...(start + count))
      end

      # `array[range]`, sharing its elements. A slice of a frozen array is
      # frozen.
      def self.slice(array, range)
        slice = array[range]
        return slice unless slice

        kind = case array
               when U8Array then U8ArraySlice
               when TypedArrayValue then TypedArraySlice
               else ArraySlice
               end
        slice = kind.new(slice)
        place = array.shared_place if array.is_a?(SharedArray)
        return slice.freeze if array.frozen? && !place

        place ||= share(array.extend(SharedArray), Place.new(Group.new, 0, slice: false))
        low = range.begin.to_i
        low += array.size if low.negative?
        share(slice, Place.new(place.group, place.start + low, frozen: place.frozen))
        slice
      end

      def self.share(array, place)
        array.shared_place = place
        place.group.add(array, place)
      end
      private_class_method :share

      # nil in an array that no longer shares anything.
      attr_accessor :shared_place

      def initialize_copy(_other)
        super
        self.shared_place = nil
      end

      def freeze
        return super unless shared_place

        shared_place.frozen = true
        self
      end

      def frozen? = shared_place ? shared_place.frozen : super

      def []=(*args)
        place = writable_place
        return super unless place

        index = args[0]
        if args.size == 2 && index.is_a?(::Integer) && is_a?(TypedArrayValue) && !index.between?(-size, size - 1)
          raise Tungsten::Error, "array index out of bounds"
        end
        return grow_or_write(place) { super } unless args.size == 2 && index.is_a?(::Integer) && index < size

        super
        place.group.written(self, place, index % size, 1)
      end

      def push(*)
        place = writable_place
        return super unless place
        return grow_or_write(place) { super } if place.slice?

        from = size
        super
        place.group.written(self, place, from, size - from)
        self
      end
      alias append push

      def <<(value) = push(value)

      def pop(*)
        writable_place
        super
      end

      def shift(*)
        place = writable_place
        return super unless place

        before = size
        shifted = super
        place.start = empty? ? 0 : place.start + before - size
        shifted
      end

      def unshift(*values)
        place = writable_place
        return super unless place
        return grow_or_write(place) { super } if place.slice? || place.start < values.size

        super
        place.start -= values.size
        place.group.written(self, place, 0, values.size)
        self
      end
      alias prepend unshift

      def clear
        place = writable_place
        super
        place.start = 0 if place
        self
      end

      # The block sees what was written before it, also through another array.
      def map!
        return super unless block_given? && writable_place

        each_index { |index| self[index] = yield(self[index]) }
      end
      alias collect! map!

      %i[
        compact! concat delete delete_at delete_if fill filter! flatten! insert keep_if reject! replace
        reverse! rotate! select! shuffle! slice! sort! sort_by! uniq!
      ].each do |name|
        define_method(name) do |*args, **options, &block|
          place = writable_place
          return super(*args, **options, &block) unless place

          grow_or_write(place) { super(*args, **options, &block) }
        end
      end

      private

      def writable_place
        place = shared_place
        raise ::FrozenError.new("can't modify frozen Array", receiver: self) if place&.frozen

        place
      end

      # Runs a write to any of the elements.
      def grow_or_write(place)
        before = size
        yield
      ensure
        if place.slice? && size > before
          place.group.remove(self)
          self.shared_place = nil
        else
          place.group.written(self, place, 0, size)
        end
      end
    end

    # Slices have classes of their own because Ruby takes long to collect an
    # object that was extended.
    class ArraySlice < ::Array
      include SharedArray
    end

    class TypedArraySlice < TypedArrayValue
      include SharedArray
    end

    class U8ArraySlice < U8Array
      include SharedArray
    end
  end
end
