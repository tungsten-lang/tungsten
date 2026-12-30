require "open3"
require "timeout"
require "json"
require "digest"
Dir.chdir(File.expand_path("..",__dir__))
$stdout.sync = true
def measure(cmd, capture: false, codes: [0])
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  if capture
    text,err,status = Open3.capture3({"LC_ALL"=>"C"}, *cmd, binmode: true)
    abort err unless codes.include?(status.exitstatus)
    return [text, status.exitstatus]
  end
  pid = spawn({"LC_ALL"=>"C"}, *cmd, out: File::NULL)
  begin
    status = Timeout.timeout(30) { Process.wait2(pid).last }
  rescue Timeout::Error
    Process.kill("KILL", pid)
    Process.wait(pid)
    raise
  end
  elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC)-t)*1000
  abort "#{cmd} failed" unless codes.include?(status.exitstatus)
  elapsed.round(4)
end

def race(cmds, rounds, codes: [0])
  outputs = cmds.transform_values { |cmd| measure(cmd,capture:true,codes:) }
  ref = outputs.values.first
  outputs.each do |name, output|
    abort "#{name} differs #{output.first[0,55].inspect} vs #{ref.first[0,55].inspect}" unless output == ref
  end
  times = cmds.transform_values { [] }
  rounds.times do |i|
    names = cmds.keys.rotate(i/2)
    names.reverse! if i.odd?
    names.each { |k| times[k] << measure(cmds[k],codes:) }
  end
  medians = times.transform_values { |a| a.sort[a.size/2] }
  puts medians
  {commands:cmds, sha256:Digest::SHA256.hexdigest(ref.first),exit:ref.last, wall_ms:times, median_ms:medians}
end

if $PROGRAM_NAME == __FILE__
  sizes = {"nbody"=>[500000,5000000],"spectral-norm"=>[1000,2500],"fannkuch-redux"=>[9,10],"mandelbrot"=>[1000,4000]}
  results = {}
  sizes.each do |key,s|
    next unless ARGV.empty? || ARGV.include?(key)
    s.each do |n|
      name = "#{key}-#{n}"
      puts name
      cmd = %w[c base w blood o3].to_h { |v| [v,["work/#{key}-#{v}",n.to_s]] }
      results[name] = race(cmd, ENV.fetch("ROUNDS","9").to_i)
    end
  end
  File.write("capture/loops.json",JSON.pretty_generate(results)+"\n")
end
