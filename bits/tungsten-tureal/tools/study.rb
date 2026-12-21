require "base64"
require "erb"

# Embed every image so an extracted demo works offline.
def write_study(prefix, version, title, panels, measurements, zoom: false)
  template = File.read(File.join(__dir__, "study.erb"))
  File.write("#{prefix}.html", ERB.new(template).result(binding))
  puts "Wrote #{prefix}.html"
end

def image(file)
  bytes = File.binread("#{file}.png")
  abort "Unexpected capture #{file}" unless [[1920,1080],[1440,900]].include?(bytes[16,8].unpack("NN"))
  "data:image/png;base64,#{Base64.strict_encode64(bytes)}"
end
