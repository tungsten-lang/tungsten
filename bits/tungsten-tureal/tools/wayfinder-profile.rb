#!/usr/bin/env ruby
# Match the live geometry on every frame of each pair. The hint may
# change the upload time and the dormant byte count before the click.
class WayfinderProfile
  MODES = %w[plain hint].freeze
  STAGES = {"Hover" => 0..23, "Click" => 24..24, "After" => 25..47, "Whole route" => 0..47}.freeze
  attr_reader :style

  def initialize(path, style)
    @style = style
    rays = style == "sky" ? 1769472 : 884736
    lines = File.readlines(path).grep(/^(Step|Pair) /)
    @samples = {"plain" => [], "hint" => []}
    workload = {}
    1.upto(6) do |pair|
      (pair.odd? ? MODES : MODES.reverse).each do |mode|
        raise "Wrong pair" unless lines.shift&.strip == "Pair #{style} #{pair} #{mode}"
        hint = mode == "hint"
        4.times do |leg|
          @samples.fetch(mode) << 48.times.map do |i|
            tokens = lines.shift.to_s.split
            raise "Step #{pair} #{mode} #{leg} #{i}" unless tokens.size == 16 && tokens.take(3) == ["Step",leg.to_s,i.to_s]
            elapsed, cpu = tokens[3, 2].map { |x| Float(x) }
            raise "Invalid timing" unless [elapsed,cpu].all? { |t| t.finite? && t.positive? }
            built, prepared, triangles, pending, active, bytes, cells, traced, layers, ready = tokens[5, 10].map { |x| Integer(x) }
            raise "Invalid prediction" unless tokens.last == (hint && i == 24).to_s
            raise "Storage" unless bytes.between?(0,32*1024*1024) && built.between?(0,2) && prepared.between?(0,2-built)
            raise "Unexpected activation" unless prepared == (hint && i == 24 ? 2 : 0)
            raise "Hover state" unless ready == (hint && i >= 16 ? 16 : -1)
            raise "Layer budget" unless layers == (hint && i < 24 ? ((i-7)*3).clamp(0,24) : 0)
            if i == 24
              raise "Missing meshes" unless built + prepared == 2
              raise "Wrong lighting work" unless [cells,traced] == (hint ? [0,0] : [221184,rays])
            end
            work = [built+prepared,triangles,pending,active]
            work << bytes if i >= 24
            work += [cells,traced] unless i == 24
            raise "Mismatched work at #{leg}/#{i}" unless (workload[[leg,i]] ||= work) == work
            [elapsed,cpu]
          end
        end
      end
    end
    raise "Extra data" unless lines.empty?
  end

  def median(values)
    a = values.sort
    (a[(a.size-1)/2] + a[a.size/2])/2.0
  end

  def stats(stage, mode)
    rows = @samples.fetch(mode).flat_map { |frames| frames[STAGES.fetch(stage)] }
    wall,cpu = rows.transpose
    [median(wall),wall.sort[(wall.size*0.95).ceil-1],median(cpu),wall.sum/wall.size,wall.count { |t| t > 1000.0/30 }]
  end

  def paired
    changes = MODES.map { |mode| @samples.fetch(mode).map { |frames| frames[24].first } }
      .transpose.map { |a,b| b-a }
    [median(changes),changes.count(&:negative?)]
  end

  def summary
    delta,wins = paired
    lines = [format("%s  paired click change %+.2f ms, faster %d/24", style, delta, wins),
             "Phase       Mode       p50     p95     CPU    Mean    > 33.33 ms"]
    STAGES.each_key do |stage|
      MODES.each do |mode|
        lines << format("%-11s %-7s %6.2f  %6.2f  %6.2f  %6.2f   %d", stage, mode, *stats(stage, mode))
      end
    end
    lines.join("\n")
  end
end

if $PROGRAM_NAME == __FILE__
  ARGV.each do |path|
    style = File.basename(path, ".txt").split("-").last
    puts WayfinderProfile.new(path, style).summary
  end
end
