require_relative "race"
require "fileutils"
# Regular text files with UTF-8, a repeated needle, and an unterminated tail.
a,b = %w[work/log.a work/log.b]
begin
  inputs = ["", "\n", "a\naa\n", "abc\nx\nabcabc", "12345678\n\nββ\nβ", "a"*128+"\n"]
  rng=Random.new(74)
  10.times { inputs << Array.new(1024){["a","b","c","β","\n"].sample(random:rng)}.join }
  inputs.each_with_index do |s,i|
    File.write(a,s)
    File.write(b,s)
    [%w[wc -l],%w[grep -Fc a],%w[grep -Fc abc],%w[grep -Fc β],%w[grep -Fc zz],%w[diff -q]].each do |name,flag,*args|
      args << a
      args << b if name=="diff"
      l=measure(["/usr/bin/#{name}",flag,*args],capture:true,codes:[0,1])
      r=measure(["work/#{name}",*args],capture:true,codes:[0,1])
      abort "#{s[0,12].inspect} #{name} #{args} #{l} != #{r}" unless l==r
    end
  end
  puts "#{inputs.length*6} output and status checks passed"
  chunk=(0...4096).map { |i| "%06d I thermocouple 74  %s\n"%[i,i%97==0 ? "pressure excursion pressure excursion" : "nominal sample in chamber four        "] }.join
  File.open(a,"wb"){ |f| 64.times {f.write(chunk)} }
  FileUtils.copy_file(a,b)
  results={bytes:File.size(a),lines:4096*64}
  run=lambda do |name,flag,*args|
    puts "#{name} #{args}"
    race({"system"=>["/usr/bin/#{name}",flag,*args],"tungsten"=>["work/#{name}",*args]},11,codes:[0,1])
  end
  results[:grep]=run["grep","-Fc","pressure excursion",a]
  results[:wc]=run["wc","-l",a]
  results[:equal]=run["diff","-q",a,b]
  File.open(b,"r+b") { |f| f.seek(File.size(a)*3/4); f.write("!") }
  results[:different]=run["diff","-q",a,b]
  File.write("capture/ports.json",JSON.pretty_generate(results)+"\n")
ensure
  FileUtils.rm_f([a,b])
end
