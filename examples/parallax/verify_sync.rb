# Decode from sample zero so edit lists and codec priming are included.
# Check a short transient-rich section of the mux against its source PCM.
require "open3"
def mono(path, stop)
  cmd = %W[ffmpeg -v error -nostdin -i #{path} -t #{stop} -map 0:a:0 -ac 1 -ar 48000 -f f32le -]
  out, err, rc = Open3.capture3(*cmd, binmode: true)
  abort err unless rc.success?
  out.unpack("e*")
end

references = {
  "Parallax"=>[".build/final.wav", 41.58],
  "Trailer"=>[".build/final.wav", 41.58],
  "Quench"=>[".build/seal.wav", 6.58],
  "Boiling"=>["release/Boiling-Sound.wav", 8.8],
  "Return"=>["release/Return-Sound.wav", 6.0],
  "Solos"=>["release/Solos.wav", 5.31]
}
ARGV.each do |name|
  if name=="Flakes"
    source = "release/Flakes-Sound.wav"
    times = [2.10,3.81,5.56,8.76,13.3,20.34,25.76,29.26]
  elsif name=="Residue"
    source = "release/Residue-Sound.wav"
    times = [1.7,4.1,7.05,12.3,15.61,17.73]
  elsif name=="HotMetal"
    source = "release/HotMetal-Sound.wav"
    times = [1.175,7.15,13.175,16.37]
  elsif name=="Midair"
    source = "release/Midair-Sound.wav"
    times = [2.375,8.375,14.375]
  elsif name=="Cascade"
    # Check the softest landings in both families as well as initial
    # contact. A silent window cannot pass a correlation check.
    source = "release/Cascade-Sound.wav"
    flights = File.binread(".build/flights.bin").unpack("e*").each_slice(40).to_a
    times = File.readlines("research/cascade.txt").grep(/^cascade /).each_with_index.flat_map do |line,part|
      origin,site,birth = line.split.drop(1).map(&:to_f)
      tree = flights.select { |f| f.take(2)==[site,birth] }
      tree.map { |f| (f[15]-origin)/30 + 12*part - 0.025 }.sort
    end
    raise "missing cascade reference" if times.empty?
  else
    source, t = references.fetch(name)
    times = [t]
  end
  ref = mono(source,times.max+0.4)
  track = mono("release/#{name}.mp4",times.max+0.4)
  times.each do |t|
    first = (t*48000).round
    sample = (first...first+12000).step(13)
    power = sample.sum { |i| ref[i]**2 }
    raise "silent source at #{t}" unless power.positive?
    score = lambda do |delay|
      sum = cross = 0.0
      sample.each do |i|
        x = track[i+delay]
        sum += x*x
        cross += ref[i]*x
      end
      sum.positive? ? cross / Math.sqrt(sum*power) : 0.0
    end
    match = score.call(0)
    unless match.finite? && match >= 0.96
      best = (-2400..2400).max_by { |offset| score.call(offset) }
      raise "#{name} unexpected audio lag #{best}, r=#{score.call(best)} at #{t}s"
    end
    puts "%s, %.2f s, decoded audio correlation %.5f at zero lag" % [name,t,match]
  end
end
