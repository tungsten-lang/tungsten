use ../lib/satori

# A projected dimension is different from a qualified identifier, even
# when the receiver happens to be one name.
source = Session.new(".")
source.quiet = true
source.run_import("core")
source.run_source("shape Row (n : ℕ) := ℕ → ℕ\n")
shapes = ["Row ((V.sample_frame B).ambient)", "Row ((F).dim)", "Row ((p).1)",
          "Row (((f x).y).z + 1)", "Row (F.dim)"]
writer = SatcWriter.new
shapes.each_with_index -> (text, i)
  sh = source.shape_from_text(text)
  if !shape_eq(sh, source.shape_from_text(shape_show(sh)))
    raise "dimension changed on printing " + text
  sig = source.elab.make_shape_sig([["v", sh]], sh)
  writer.add_shape_sig("probe" + i.to_s, sig)
path = "/tmp/satori-cache-projected-dimensions.satc"
File.atomic_write(path, writer.serialize("dimensions"))
restored = Session.new(".")
restored.quiet = true
restored.run_import("core")
restored.run_source("shape Row (n : ℕ) := ℕ → ℕ\n")
if !restored.satc_try_load("dimensions", path)
  raise "cannot reload projected dimensions"
shapes.each_with_index -> (text, i)
  sig = restored.elab.shape_sigs["probe" + i.to_s]
  expected = source.shape_from_text(text)
  if sig == nil || !shape_eq(sig.params[0][1], expected) || !shape_eq(sig.result, expected)
    raise "cached shape mismatch " + text
<< "Projected parameter and result dimensions passed"
