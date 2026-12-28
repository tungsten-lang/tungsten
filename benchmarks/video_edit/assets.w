# logo.png and title.png for both programs, and where they go.
dir = ARGV[0]
c = Canvas.new(420, 420)
ring = Canvas.radial(0.5, 0.5, 0.5, [[0, "#ffd79a"], [0.75, "#ff8a3c"], [1, "#b0341a"]], units: :bbox)
c.circle(210, 210, 200, fill: ring, fill_opacity: 0.55)
c.circle(210, 210, 188, fill: "none", stroke: "#ffffff", width: 10, stroke_opacity: 0.9)
c.text(210, 285, "W", size: 230, weight: "bold", anchor: :middle, fill: "#ffffff")
c.write_png("[dir]/logo.png")
c.close
# The title exactly as FrameEffects#text would lay it out, cut to its ink.
s = "Tungsten 4K"
style = {size: 190, weight: "bold", fill: "#ffffff"}
p = Canvas.new(1, 1)
m = p.measure_text(s, style)
left = m[:left].floor.to_i - 4
top = m[:top].floor.to_i - 4
w = m[:right].ceil.to_i + 4 - left
h = m[:bottom].ceil.to_i + 4 - top
w += w % 2
h += h % 2
t = Canvas.new(w, h)
t.text(0 - left, 0 - top, s, style)
t.write_png("[dir]/title.png")
<< "title [w]x[h] at [200 + left],[330 + top]"
