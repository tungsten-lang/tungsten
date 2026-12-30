require "json"
require "net/http"
require "socket"
Dir.chdir(__dir__)
port = TCPServer.open("127.0.0.1", 0) { |s| s.addr[1] }
env = {"OLLAMA_HOST" => "127.0.0.1:#{port}", "OLLAMA_NO_CLOUD" => "1"}
child = spawn(env, "ollama", "serve", out: "../.build/interview.log", err: [:child, :out])
begin
  local = Net::HTTP.new("127.0.0.1", port, nil)
  local.read_timeout = 150
  100.times do
    break if (local.get("/api/tags").code == "200" rescue false)
    sleep 0.1
  end
  input = "What strikes you about the design of this programming language, Tungsten? Give your candid personal opinion in one sentence under 13 words. No slogans.\n" + File.read("second.w") + "Actual output\n" + File.read("run.txt")
  body = {model: "qwen4:35b-a3b-nvfp4", prompt: input, think: false, stream: false, keep_alive: 0, options: {num_ctx: 2048, seed: 101, num_predict: 70}}
  answer = JSON.parse(local.post("/api/generate", body.to_json).body)
  puts answer.fetch("response")
  File.write("voice.json", JSON.pretty_generate(body.merge(response: answer["response"])) + "\n")
ensure
  Process.kill("TERM", child) rescue nil
  Process.wait(child)
end
