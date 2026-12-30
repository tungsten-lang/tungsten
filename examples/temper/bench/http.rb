require "open3"
require "net/http"
require "json"
require "socket"
require "timeout"
Dir.chdir(File.expand_path("..",__dir__))
$stdout.sync = true
def with_server(cmd)
  port = TCPServer.open("127.0.0.1",0) { |s| s.addr[1] }
  pid = spawn({"TUNGSTEN_FORGE_MAX"=>"1","DENO_NO_UPDATE_CHECK"=>"1"},*cmd,port.to_s,out:"work/server.log",err:[:child,:out])
  begin
    http=Net::HTTP.new("127.0.0.1",port,nil)
    http.read_timeout=2
    res=nil
    50.times do
      begin
        res=http.get("/")
        break
      rescue Errno::ECONNREFUSED
        sleep 0.1
      end
    end
    abort "#{cmd} #{res&.body.inspect} #{File.read("work/server.log")}" unless res&.code == "200" && res.body=="Hello World\n"
    yield "http://127.0.0.1:#{port}/"
  ensure
    Process.kill("TERM",pid) rescue nil
    Process.wait(pid)
  end
end
def run(*cmd)
  s,e,status=Open3.capture3(*cmd)
  abort "#{cmd.inspect} #{status.inspect} "+s+e unless status.success?
  s+e
end
servers={"Forge max"=>["work/forge_max"],"Forge routes"=>["work/forge"],"Rust std"=>["work/rust"],"Go"=>["work/go"],"Bun"=>["bun","bench/hello.js"],"Deno"=>["deno","run","--allow-net=127.0.0.1","bench/hello.js"],"Node"=>["node","bench/hello.js"]}
clients={"Hammer"=>["../../bits/tungsten-hammer/bin/hammer","--max","-c","32","-w","2","-p","h11","-b","1","-d"],"wrk"=>["wrk","-c32","-t2","-d"]}
data={}
servers.each do |server,cmd|
  with_server(cmd) do |url|
    clients.each do |client,tool|
      next if client=="wrk" && server!="Forge max"
      puts "#{server} / #{client}"
      run(*tool,"1",url)
      samples = Array.new(3) do
        log=run(*tool,"3",url)
        puts log
        rate=log[%r{(?:req/sec|Requests/sec|Req/sec):\s*([0-9.eE+-]+)}i,1].to_f
        if (m=log.match(%r{([0-9.]+)([KMG]?) req/s}))
          rate=m[1].to_f*{"K"=>1e3,"M"=>1e6,"G"=>1e9,""=>1}.fetch(m[2])
        end
        abort "failed trial" if rate<=0 || log.match?(/(?:errors:\s*[1-9]|timeouts:\s*[1-9]|[345]xx:\s*[1-9]|non-2xx|socket errors)/i)
        {rps:rate,log:}
      end
      data["#{server} / #{client}"]={cmd:,tool:,samples:,median:samples.map{|s|s[:rps]}.sort[1]}
      File.write("capture/http.json",JSON.pretty_generate(data)+"\n")
    end
  end
end
