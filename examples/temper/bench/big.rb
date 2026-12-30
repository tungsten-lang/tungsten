require_relative "race"
sizes = {100000=>[400,400,60],1000000=>[60,60,6],8000000=>[40,20,4]}
report={}
sizes.each do |bits, counts|
  cmds = %w[w gmp blood].map { |v| ["work/#{v}-mul",bits.to_s] }
  output = cmds.map { |cmd| measure(cmd+["1"],capture:true).first.strip.to_i }
  abort "bit lengths disagree" unless output.uniq.size==1 && output.first > bits
  values = %w[Tungsten GMP Blood].to_h { |name| [name,[]] }
  5.times do |i|
    order = [0,1,2].rotate(i)
    order.reverse! if i.odd?
    order.each do |j|
      low = measure(cmds[j]+["1"])
      high = measure(cmds[j]+[(counts[j]+1).to_s])
      values.values[j] << {one_ms:low,many_ms:high,extra:counts[j],ms:(high-low)/counts[j]}
    end
  end
  medians=values.transform_values{|rows|rows.map{|r|r[:ms]}.sort[2]}
  p [bits,medians]
  report[bits]={commands:cmds,bit_length:output.first,values:,median_ms:medians}
end
File.write("capture/big.json",JSON.pretty_generate(report)+"\n")
