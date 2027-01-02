# frozen_string_literal: true

def check_discharge(satori, dir)
  imports, _, proof = check_inference(satori, dir, "discharge.sat", 4, direct: false)
  square = proof.split("+ problem.transported_square").last
  %w[wc.square wc.single wc.pieri lift].each do |rule|
    abort "missing inferred application of #{rule}" unless square.include?("apply #{rule} ")
  end
  controls = File.read(File.join(__dir__, "discharge_failures.sat")).delete_prefix(imports).strip.split(/\n\n+/)
  check_open(satori, dir, imports, controls, 3)
end

def check_conservation(satori, dir)
  imports, _, proof = check_inference(satori, dir, "conservation.sat", 7, direct: false)
  laws = proof.split(/^\+ problem\./).drop(1).to_h { |q| [q.split.first, q.scan(/^    induction /).size] }
  abort "missing invented induction lemmas" unless laws.values.all?(&:positive?) && laws.fetch("independent") >= 2
  controls = File.read(File.join(__dir__, "conservation_failures.sat")).strip.split(/\n\n+/)
  check_open(satori, dir, imports, controls, 4)
end

def run_inference(satori)
  Dir.mktmpdir("satori-inference") do |dir|
    check_discharge(satori, dir)
    check_conservation(satori, dir)
    _, _, proof = check_inference(satori, dir, "polynomial_roots.sat", 11)
    roots = proof.scan(/^  use (.*)$/).flatten
    abort proof unless roots == %w[3 -7 -2/3 17/5 9 100001 -13 -3/2 -5/7 -2/3 13]
    check_inference(satori, dir, "signed_factors.sat", 12)
    check_inference(satori, dir, "diagonal_maps.sat", 10)
    check_inference(satori, dir, "map_transport.sat", 20)
    check_inference(satori, dir, "named_transport.sat", 6)
    check_inference(satori, dir, "cyclic_identities.sat", 11)
    check_inference(satori, dir, "contractions.sat", 8)
    sums, = check_inference(satori, dir, "symmetric_sums.sat", 4)
    _, _, proof = check_inference(satori, dir, "translations.sat", 2, direct: false)
    abort proof unless proof.scan(/^  use fun \w+ => \w+ \+ (\d+)$/).flatten == %w[1 18]
    imports, = check_inference(satori, dir, "natural_products.sat", 8)
    check_inference(satori, dir, "fermat_cases.sat", 7)
    [["inference_failures", "", 15], ["map_failures", "", 12], ["named_transport_failures", "", 3],
     ["cyclic_failures", "", 8], ["contraction_failures", sums, 7], ["natural_failures", imports, 4]].each do |file, context, count|
      controls = File.read(File.join(__dir__, "#{file}.sat")).strip.split(/\n\n+/)
      check_open(satori, dir, context, controls, count)
    end
  end
end
