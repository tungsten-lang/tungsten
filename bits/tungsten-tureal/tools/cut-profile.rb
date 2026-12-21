#!/usr/bin/env ruby
# The twelve fenced samples include an extra GPU wait after each pass.
# Only the eighty unfenced frames per mode count toward frame percentiles.
require "json"

class CutProfile
  attr_reader :terrain, :bindings, :geometry, :variants

  def initialize(samples, cached)
    @rows = {}
    @terrain = []
    @bindings = {}
    @geometry = []
    @variants = {}
    %w[Day Sky].each do |style|
      lines = samples.lines.grep(/^#{style} /)
      reports, lines = lines.partition { |line| line.start_with?("#{style} binds ") }
      @variants[style] = reports.map { |line| Integer(line.split.fetch(5, "0")) }
      @bindings[style] = reports.each_with_index.map do |line, i|
        _, _, location, binds, calls = line.split
        raise "Binding order" unless location.to_i == i
        [Integer(binds), Integer(calls)]
      end
      stages = lines.take(12).each_with_index.map do |line, i|
        raise "Missing stage sample" unless line.start_with?("#{style} stages #{i % 4} [")
        times = JSON.parse(line[line.index("[")..])
        validate(times, 4)
        [times[0] + times[1], times[2], times[3]]
      end
      frames = lines.drop(12).each_with_index.map do |line, i|
        _, kind, location, *columns, hit = line.split
        raise "Incomplete frame" unless kind == "frame" && location == (i % 4).to_s && hit == cached.to_s
        values = columns.map { |s| Float(s) }
        validate(values, 10)
        voxels, calls, triangles, rays, built, active, pending = values.drop(3)
        raise "Terrain still loading" unless built.zero? && pending.zero? && active.positive?
        raise "Incorrect surface work" unless voxels == (cached ? 0 : 221184) && [calls, triangles].all? { |v| v.zero? == cached }
        raise "Incorrect path work" unless rays == (cached ? 0 : (style == "Day" ? 884736 : 1769472))
        @terrain << active
        @geometry << [calls, triangles, rays]
        raise "Binding count" if !reports.empty? && @bindings[style].fetch(i % 4).last != calls
        values.take(3)
      end
      raise "Sample count" unless stages.size == 12 && frames.size == 80
      @rows[style] = frames.transpose.flat_map do |column|
        sorted = column.sort
        [sorted[39], sorted[75]]
      end + stages.transpose.map { |column| column.sort[5] }
    end
  end

  def validate(values, count)
    raise "Invalid measurements" unless values.size == count && values.all? { |v| v.finite? && v >= 0 }
  end

  def metrics(style)
    @rows.fetch(style)
  end

  def self.shaders(path)
    modes = {"general" => {}, "static" => {}}
    File.read(path).split(/^Trial /).drop(1).each do |block|
      heading, data = block.split("\n", 2)
      mode, n = heading.split
      trials = modes.fetch(mode)
      raise "Trial order" unless %w[1 2 3].include?(n) && !trials.key?(n)
      run = new(data, false)
      run.bindings.each do |style, rows|
        raise "Incomplete counts" unless rows.size == 4
        rows.each_with_index do |(binds, calls), i|
          count = run.variants.fetch(style)[i]
          raise "Missing grouping" unless binds.between?(1, calls-1)
          active = mode == "static" ? count.between?(1, calls) : count.zero?
          raise "Unexpected shader" unless active
        end
      end
      trials[n] = run
    end
    modes.each_value do |trials|
      raise "Missing trials" unless trials.size == 3
      raise "Changing variants" unless trials.values.map(&:variants).uniq.size == 1
    end
    runs = modes.values.flat_map(&:values)
    %i[geometry terrain bindings].each do |key|
      raise "Different workload" unless runs.map(&key).uniq.size == 1
    end
    modes
  end

  def self.load(path)
    modes = {"terrain" => {}, "cached" => {}}
    File.read(path).split(/^Trial /).drop(1).each do |block|
      heading, data = block.split("\n", 2)
      mode, n = heading.split
      modes["separate"] ||= {} if mode == "separate"
      trials = modes.fetch(mode)
      raise "Trial order" unless %w[1 2 3].include?(n) && !trials.key?(n)
      trials[n] = new(data, mode == "cached")
    end
    raise "Missing trials" unless modes.values.all? { |trials| trials.size == 3 }
    raise "Terrain changed" unless modes.values.flat_map(&:values).map(&:terrain).uniq.size == 1
    if modes.key?("separate")
      direct = modes.fetch("separate").values
      grouped = modes.fetch("terrain").values
      raise "Geometry changed" unless (direct + grouped).map(&:geometry).uniq.size == 1
      raise "Shaders changed" unless (direct + grouped).map(&:variants).uniq.size == 1
      modes.each do |mode, trials|
        raise "Unstable material use" unless trials.values.map(&:bindings).uniq.size == 1
        trials.values.first.bindings.each_value do |rows|
          raise "Incomplete captures" unless rows.size == 4
          rows.each do |binds, calls|
            valid = case mode
                    when "cached" then binds.zero? && calls.zero?
                    when "separate" then binds == calls && binds.positive?
                    else binds.positive? && binds < calls
                    end
            raise "Incorrect binding policy" unless valid
          end
        end
      end
    end
    modes
  end
end

if $PROGRAM_NAME == __FILE__
  puts "Mode             wall p50/p95   CPU p50/p95    GI p50/p95     grid   trace  light"
  modes = ARGV.delete("--shaders") ? CutProfile.shaders(ARGV.fetch(0)) : CutProfile.load(ARGV.fetch(0))
  modes.each do |mode, trials|
    %w[Day Sky].each do |style|
      medians = trials.values.map { |run| run.metrics(style) }.transpose.map { |v| v.sort[1] }
      puts format("%-13s" + " %6.2f" * 9, "#{style} #{mode}", *medians)
    end
  end
end
