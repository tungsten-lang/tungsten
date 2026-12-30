# strip.w: bars 53 to 56 of the score, engraved by our own notation engine, for the film's score scene.
# usage: strip <score.txt> <bars.csv> <notation.txt> <out.png> <out.txt>
use ../../../../arranger/lib/arranger/glue
use ../../../../arranger/lib/engraving/notation
use scorecanvas

SC = 2
BAR0 = 52 * 384
BAR1 = 56 * 384
PX = ~1.36
GAP = ~14.0

-> main(args)
  glue_init
  all = read_hand(args[0])
  bars = []
  ls = File.read(args[1]).split("\n")
  k = 1
  while k < ls.size
    f = ls[k].strip.split(",")
    bars.push([f[0].to_i, f[1].to_i]) if f.size == 2
    k += 1
  spec = nt_spec_parse(File.read(args[2]))
  parts = [[7, "treble"], [25, "treble"], [26, "alto"], [27, "bass"], [28, "bass"]]
  w = 2440
  h = 680
  cv = Canvas.new(w, h, scale: SC)
  sc = ScoreCanvas.new
  sc.attach(cv)
  style = {fg: "#fff1da", staff: "#b79f86", lit: "#fff1da", durbar: 0, reveal: 0}
  heads = []
  x0 = ~60.0
  tk = [BAR0, BAR1]
  k = 0
  while k < parts.size
    ns = []
    i = 0
    while i < all.size
      n = all[i]
      if n[:voice] == parts[k][0] && n[:t] >= BAR0 && n[:t] < BAR1
        ns.push(n)
      i += 1
    st = {x0: x0, x1: ~2400.0, y: ~70.0 + k * ~126.0, gap: GAP, clef: parts[k][1]}
    lay = nt_layout(ns, bars, spec, [st], BAR0, BAR1, x0, ~100000.0, {fit: 0, px: PX, xmap: {ticks: [BAR0, BAR1], xs: [~290.0, ~290.0 + (BAR1 - BAR0) * PX]}, t0: BAR0, spt: ~1.0, timesig: 1})
    nt_staff(sc, st, 2, ~1.0, style)
    nt_draw(sc, lay, ~-1000000.0, ~1.0, style)
    if k == 0
      i = 0
      while i < ns.size
        heads.push([nt_x(lay, ns[i][:t]), nt_y(st, step_of(ns[i][:letter], ns[i][:oct])), ns[i][:t] - BAR0])
        i += 1
    k += 1
  sc.flush_all
  cv.rect(x0 - 2, 70, 3, 126 * 4 + 56, fill: "#b79f86")
  cv.write(args[3])
  out = w.to_s + " " + h.to_s + "\n"
  heads.each -> (q)
    out = out + q[0].round(2).to_s + " " + q[1].round(2).to_s + " " + q[2].to_s + "\n"
  File.write(args[4], out)
  << out

main(ARGV)
