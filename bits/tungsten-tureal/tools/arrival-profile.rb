#!/usr/bin/env ruby
require "json"

# Keep samples paired across processes. A fenced visit belongs only to the
# pass breakdown, never to the end-to-end frame distribution.
class ArrivalProfile
  attr_reader :modes
  PASSES = ["Through shadows", "Surface grid", "Ray updates", "Light transport",
    "Reflections", "Camera", "Temporal AA (off)", "Finish and UI"].freeze

  def initialize(path)
    @frames = Array.new(4) { [] }
    @stages = []
    counts = {}
    setups = {}
    lines = File.readlines(path).grep(/^(Pair|Visit) /)
    @modes = lines.first&.strip == "Pair 1 general" ? %w[general static] : %w[separate grouped]
    1.upto(12) do |pair|
      fenced = (pair % 3).zero?
      sides = {}
      (pair.odd? ? modes : modes.reverse).each do |mode|
        raise "Missing pair #{pair} #{mode}" unless lines.shift&.strip == "Pair #{pair} #{mode}"
        grouped = mode != "separate"
        sides[mode] = 4.times.map do |stop|
          head, sep, data = lines.shift.to_s.partition("[")
          words = head.split
          label = ["Visit", stop.to_s, grouped.to_s, fenced.to_s]
          raise "Unexpected visit #{pair} #{stop}" unless words.take(4) == label && [14,15].include?(words.size) && !sep.empty?
          times = words[4, 4].map { |t| Float(t) }
          work = words[8, 5].map { |t| Integer(t) }
          binds = Integer(words[13])
          raise "Empty grid" unless work.all?(&:positive?)
          raise "Different workload" unless (counts[stop] ||= work) == work
          raise "Inconsistent setups" unless (setups[[mode, stop]] ||= binds) == binds
          valid = grouped ? binds.between?(1, work[1] - 1) : binds == work[1]
          raise "Incorrect binding count" unless valid
          if modes.first == "general" || words.size == 15
            optimized = Integer(words.fetch(14))
            valid = mode == "general" ? optimized.zero? : optimized.between?(1, work[1])
            raise "Wrong shader count" unless valid
            if modes.first == "general"
              raise "Different bind count" unless (counts[[:binds, stop]] ||= binds) == binds
            else
              raise "Different shader count" unless (counts[[:shader, stop]] ||= optimized) == optimized
            end
            raise "Changing shader count" unless (counts[[mode, stop]] ||= optimized) == optimized
          end
          stages = JSON.parse(sep + data)
          extra = words.size == 15 ? 3 : 0
          raise "Pass count" unless stages.size == (fenced ? PASSES.size + extra : 0)
          raise "Invalid timings" unless (times + stages).all? { |v| v.finite? && v >= 0 }
          raise "Pass sum" if fenced && (times.first - stages.take(PASSES.size).sum).abs > 0.005
          fenced ? stages : times
        end
      end
      4.times do |stop|
        samples = modes.map { |mode| sides.fetch(mode)[stop] }
        (fenced ? @stages : @frames[stop]) << samples
      end
    end
    raise "Extra samples" unless lines.empty?
  end

  def median(values)
    sorted = values.sort
    (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0
  end

  def visits
    @frames.map do |pairs|
      before, after = pairs.transpose
      deltas = pairs.map { |a, b| b.first - a.first }
      [median(before.map(&:first)), median(after.map(&:first)), median(deltas), deltas.count(&:negative?)]
    end
  end

  def passes
    PASSES.each_with_index.map do |label, i|
      [label, *@stages.transpose.map { |side| median(side.map { |row| row[i] }) }]
    end
  end

  def thread
    return [] unless @stages.first.first.size > PASSES.size
    3.times.map do |i|
      [PASSES[i+1], *@stages.transpose.map { |side| median(side.map { |row| row[PASSES.size+i] }) }]
    end
  end

  def totals
    @frames.flatten(1).transpose.each_with_index.map do |side, i|
      wall, cpu, terrain, indirect = side.transpose
      [modes[i], median(wall), wall.sort[30], median(cpu), median(terrain), median(indirect)]
    end
  end

  def summary
    lines = ["Stop    #{modes.first}   #{modes.last}  paired change   faster"]
    visits.each_with_index do |row, i|
      lines << format("%4d   %7.2f   %7.2f    %+9.2f       %d/8", i + 1, *row)
    end
    totals.each do |row|
      lines << format("%-9s 32 visits, wall p50 / p95 %.2f / %.2f ms, CPU %.2f ms, terrain %.2f ms, indirect %.2f ms", *row)
    end
    lines << "Pass (16 fenced)     #{modes.first}  #{modes.last}"
    passes.each { |row| lines << format("%-18s %7.2f  %7.2f", *row) }
    lines << "Thread CPU before GPU wait" unless thread.empty?
    thread.each { |row| lines << format("%-18s %7.2f  %7.2f", *row) }
    lines.join("\n")
  end
end

puts ArrivalProfile.new(ARGV.fetch(0)).summary if $PROGRAM_NAME == __FILE__
