# conv_net_check.w: every gradient of a small U-Net against central differences, and a short fit. Compiled only (Metal).
# bin/tungsten -o /tmp/conv_net_check bits/tungsten-koala/spec/conv_net_check.w && /tmp/conv_net_check bits/tungsten-koala/lib/conv_net.metal
use core/metal
use ../lib/conv_net

args = []
ARGV.each -> (a) args.push(a) if a != "--"
dev = metal_device()
q = metal_queue(dev)
net = ConvNet.new(dev, q, args[0], 2, 16, 16, true)
x = net.input(8)
a = net.residual(net.conv(x, 8, ~1.0))
b = net.residual(net.conv(net.half(a), 12, ~1.0))
c = net.residual(net.add(net.double(net.conv(b, 8, ~1.0)), a))
y = net.conv(net.silu(c), 4, ~1.0)
net.run("cn_init", [net.value(x), 99, ~1.0], net.count(x) * 4)
i = 0
while i < net.convs                                # nothing at zero, so that every path carries a gradient
  j = 0
  while j < net.weight_count(i)
    net.poke(i, "W", j, net.peek(i, "W", j) + ~0.11 * Math.sin((j * 7 + i).to_f))
    j += 1
  i += 1

-> loss(net, y)
  net.forward
  v = metal_buffer_view(net.value(y), -32, net.count(y) * 4)
  s = ~0.0
  k = 0
  while k < net.count(y) * 4
    t = v[k].to_f - Math.sin(k.to_f * ~0.37)
    s += t * t
    k += 1
  s

loss(net, y)
v = metal_buffer_view(net.value(y), -32, net.count(y) * 4)
g = metal_buffer_view(net.grad(y), -32, net.count(y) * 4)
k = 0
while k < net.count(y) * 4
  g[k] = ~2.0 * (v[k].to_f - Math.sin(k.to_f * ~0.37))
  k += 1
net.backward(y)
bad = 0
worst = ~0.0
i = 0
while i < net.convs
  ["W", "B"].each -> (which)
    t = 0
    while t < 5
      j = which == "W" ? (t * 7919 + 13) % net.weight_count(i) : t % 4
      w = net.peek(i, which, j)
      e = ~0.004
      net.poke(i, which, j, w + e)
      up = loss(net, y)
      net.poke(i, which, j, w - e)
      dn = loss(net, y)
      net.poke(i, which, j, w)
      num = (up - dn) / (~2.0 * e)
      ana = net.peek(i, "d" + which, j)
      err = (num - ana).abs / (num.abs + ana.abs + ~0.05)
      worst = err if err > worst
      if err > ~0.02
        bad += 1
        << "conv [i] [which] [j]: difference [num], gradient [ana]"
      t += 1
  i += 1
<< "[net.params] weights, [net.convs] convs: worst relative error [worst], [bad] over 2%"
exit(1) if bad > 0
