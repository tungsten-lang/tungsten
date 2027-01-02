# frozen_string_literal: true

require "digest"
require "open3"

# A benchmark must not silently find a different checkout's search engine.
# Keep releases in separate directories. Pre-split releases implement prove
# themselves. Probe the actual entry point once, outside timed runs.
class SatoriRelease
  attr_reader :checker, :discovery

  def initialize(path)
    @checker = File.realpath(path)
    help, err, status = Open3.capture3(@checker, "--help")
    raise ArgumentError, "cannot identify Satori release #{@checker} #{err}" unless status.success? && help.include?("satori prove")

    @discovery = @checker
    return unless help.include?("SATORI_DISCOVER_BIN")

    sibling = File.join(File.dirname(@checker), "satori-discover")
    unless File.file?(sibling) && File.executable?(sibling)
      raise ArgumentError, "build the matching discovery executable at #{sibling}"
    end
    @discovery = File.realpath(sibling)
    # Even a mispackaged checker in the discovery slot must fail closed.
    usage, = Open3.capture3({ "SATORI_DISCOVER_BIN" => File::NULL }, @discovery, "prove")
    raise ArgumentError, "invalid discovery executable #{@discovery}" unless usage.include?("usage: satori prove")
  end

  def self.compare!(current, previous)
    return unless File.identical?(current.discovery, previous.discovery)

    raise ArgumentError, "both releases use #{current.discovery}. Build each release in its own directory"
  end

  def fingerprint
    { checker: Digest::SHA256.file(@checker).hexdigest, discovery: Digest::SHA256.file(@discovery).hexdigest }
  end

  def command(action)
    action == "prove" || action.start_with?("discover-") ? @discovery : @checker
  end
end
