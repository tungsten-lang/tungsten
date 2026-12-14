# frozen_string_literal: true

# Run after scripts/prepare_qwen4.sh. A single process should handle
# independent turns and recover from errors without reloading the model.
require "open3"
require "timeout"

llama = File.expand_path("../bin/llama", __dir__)
prompt = "What is 19 times 23? Reply with the number alone."
_, error, status = Open3.capture3(llama, "run", "qwen4", prompt, "0")
raise "invalid limit was not rejected" unless !status.success? && error.include?("max_tokens")

requests = [
  [prompt, /\A437\z/],
  ["Réponds uniquement en chiffres. Combien font 7 × 9 ?", /\A63\z/],
  [" x" * 2090, /\AERROR .*2048/],
  [prompt, /\A437\z/]
]

Open3.popen2(llama, "serve", "qwen4") do |input, output, child|
  begin
    raise "missing READY" unless Timeout.timeout(90) { output.gets } == "READY\n"

    requests.each do |text, expected|
      input.puts(text)
      reply = Timeout.timeout(120) { output.gets }&.chomp
      raise "expected #{expected}, got #{reply.inspect}" unless expected.match?(reply)
    end
    input.close
    raise "server failed" unless Timeout.timeout(15) { child.value }.success?
  ensure
    Process.kill("TERM", child.pid) if child.alive?
  end
end

puts "Qwen 4 native server checks passed"
