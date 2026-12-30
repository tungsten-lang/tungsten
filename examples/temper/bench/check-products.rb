# Untimed independent product check. Use the operands from the measured
# programs, but print every decimal digit and compare with Ruby's Integer.
require "digest"
require "json"
require "fileutils"
require "open3"
Dir.chdir(File.expand_path("../../..", __dir__))
t = File.expand_path("examples/temper")
b = "#{t}/work"
d = "#{b}/product"
FileUtils.mkdir_p(d)
blood = ENV.fetch("BLOOD", File.expand_path("build/lifetimes/dev/blood"))
ENV["BLOOD_STD_STORE"] ||= File.join(File.dirname(blood), "std-store")
ENV["TUNGSTEN_BACKEND"] = "clang"
FileUtils.cp("#{b}/big/package.blood", d)
File.write("#{d}/check.w", File.read("#{t}/bench/mul.w").split("bits =").first + "<< x * y\n")
File.write("#{d}/main.blood", File.read("#{t}/bench/mul.blood").split("        let bits:").first + <<~'CODE')
        let product = x.mul(y)
        std.sys.Stdio.write_out("$product\n")?
    }
}
CODE
system("bin/tungsten", "--release", "-o", "#{d}/tw", "#{d}/check.w", exception: true)
Dir.chdir(d) do
  system(blood, "build", "--release", "--lto=thin", "-o", "#{d}/blood", exception: true)
  system("clang", "-O3", "-I/opt/homebrew/include", "-L/opt/homebrew/lib", "-lgmp", "-DFULL_PRODUCT", "#{t}/bench/gmp_mul.c", "-o", "gmp", exception: true)
  results = {}
  [100_000, 1_000_000, 8_000_000].each do |bits|
    expected = (3**(bits * 1000 / 1585) * 7**(bits * 1000 / 2808)).to_s
    results[bits] = {digits: expected.size, sha256: Digest::SHA256.hexdigest(expected)}
    %w[tw gmp blood].each do |program|
      actual, status = Open3.capture2("./#{program}", bits.to_s, "1")
      abort "#{program} at #{bits}" unless status.success? && actual.chomp == expected
      puts "#{program} at #{bits} agrees in all #{expected.size} digits"
      $stdout.flush
      results[bits][program] = true
    end
  end
  File.write("#{t}/capture/products.json", JSON.pretty_generate(results)+"\n")
end
