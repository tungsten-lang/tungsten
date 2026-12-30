# Interview the locally installed model on a private loopback socket.
require "net/http"
require "json"
require "socket"
Dir.chdir(File.expand_path("..", __dir__))
port = TCPServer.open("127.0.0.1", 0) { |s| s.addr[1] }
pid = spawn({"OLLAMA_HOST"=>"127.0.0.1:#{port}", "OLLAMA_NO_CLOUD"=>"1"}, "ollama", "serve", out: "work/ollama.log", err: [:child,:out])
begin
  http = Net::HTTP.new("127.0.0.1", port, nil)
  http.read_timeout = 240
  40.times do
    break if (http.get("/api/tags").code == "200" rescue false)
    sleep 0.25
  end
  question = "Here are real examples in Tungsten, a self-hosted programming language. << prints a value. Give your own opinion of the language design in one short sentence (12 words or fewer). Be specific. Don't use marketing language.\n" +
    %w[trip energy fraction].map { |f| File.read("capture/#{f}.w") + "Output " + File.read("capture/#{f}.out") }.join("\n")
  req = {model:"qwen4:35b-a3b-nvfp4", prompt:question, stream:false, think:false, keep_alive:0, options:{num_ctx:2048,num_predict:90,seed:74}}
  r = JSON.parse(http.post("/api/generate",JSON.generate(req),{"Content-Type"=>"application/json"}).body)
  abort r["error"] if r["error"]
  File.write("capture/opinion.json", JSON.pretty_generate(req.merge(response:r.fetch("response")))+"\n")
  puts r["response"]
ensure
  Process.kill("TERM",pid) rescue nil
  Process.wait(pid)
end
