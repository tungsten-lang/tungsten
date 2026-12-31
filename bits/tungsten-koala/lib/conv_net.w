# conv_net.w: small convolutional networks, trained and run on the GPU.
#
# For special-purpose image models (a U-Net of some hundred thousand weights), not large ones. A net is a list of steps
# over nodes; a node is a batch of images with a number of channels (rounded up to fours) at one size. Forward runs the
# steps in order, backward runs them in reverse with hand-written gradients (conv_net.metal), Adam keeps a running
# average of the weights (the ones to save and use).
#
#   net = ConvNet.new(device, queue, kernel_file, batch, 64, 64, true)
#   x = net.input(8)
#   h = net.silu(net.conv(x, 32, ~1.0))
#   y = net.conv(h, 1, ~0.0)              # last number: scale of the first weights, 0 = starts at zero
#   net.forward
#   ... write dLoss/dy into net.grad(y) ...
#   net.backward(y)
#   net.adam(~0.001, ~0.999, ~1.0)    # rate, averaging, longest gradient let through
#   net.save(path)                        # and load(path) into a net built by the same calls
#
# Sizes must halve evenly as often as the net calls `half`. Compiled programs only (needs Metal).

+ ConvNet
  ro :batch, :w, :h, :steps, :params

  -> new(@dev, @q, kernel_file, @batch, @w, @h, @training)
    @lib = metal_compile_source(@dev, read_file(kernel_file))
    @pipes = {}
    @val = []
    @grad = []
    @slices = []
    @nw = []
    @nh = []
    @steps = []
    @weights = []                                 # per conv: hash of buffers and sizes
    @t = 0
    @params = 0
    @seed = 7

  -> run(name, bufs, n)
    @pipes[name] = metal_pipeline(@lib, name) if @pipes[name] == nil
    metal_dispatch_n(@q, @pipes[name], bufs, n)

  -> ints(xs)
    b = metal_buffer(@dev, xs.size * 4)
    i = 0
    while i < xs.size
      metal_buffer_write_i32(b, i, xs[i])
      i += 1
    b

  -> shape(w, h, ic, oc, add, a, b)
    ints([w, h, ic, oc, @batch, add, a, b])

  -> value(k)
    @val[k]

  -> grad(k)
    @grad[k]

  # float4s in a node
  -> count(k)
    @batch * @slices[k] * @nw[k] * @nh[k]

  -> node(slices, w, h)
    @val.push(metal_buffer(@dev, @batch * slices * w * h * 16))
    @grad.push(@training ? metal_buffer(@dev, @batch * slices * w * h * 16) : nil)
    @slices.push(slices)
    @nw.push(w)
    @nh.push(h)
    @val.size - 1

  -> input(channels)
    node((channels + 3) / 4, @w, @h)

  -> conv(x, channels, scale)
    ic = @slices[x]
    oc = (channels + 3) / 4
    w = @nw[x]
    h = @nh[x]
    z = node(oc, w, h)
    n = oc * ic * 9 * 16
    k = {"n" => n, "b" => oc * 4, "entries" => oc * ic * 9, "ic" => ic, "oc" => oc}
    k["W"] = metal_buffer(@dev, n * 4)
    k["B"] = metal_buffer(@dev, oc * 16)
    if scale > ~0.0
      run("cn_init", [k["W"], @seed, scale / Math.sqrt((ic * 4 * 9).to_f)], n)
    @seed += 1
    if @training
      ["WT", "dW", "mW", "vW", "eW"].each -> (s) k[s] = metal_buffer(@dev, n * 4)
      ["dB", "mB", "vB", "eB"].each -> (s) k[s] = metal_buffer(@dev, oc * 16)
      k["part"] = metal_buffer(@dev, n * 4 * @batch)
      k["rows"] = metal_buffer(@dev, oc * @batch * h * 16)
      run("cn_copy", [k["W"], k["eW"]], n)
    @params += n + oc * 4
    @weights.push(k)
    # forward shape; backward shapes (roles of in and out swapped) with and without adding
    @steps.push({"op" => :conv, "x" => x, "z" => z, "k" => k, "S" => shape(w, h, ic, oc, 0, 0, 1), "G" => [shape(w, h, oc, ic, 0, 0, 0), shape(w, h, oc, ic, 1, 0, 0)]})
    z

  -> silu(x)
    z = node(@slices[x], @nw[x], @nh[x])
    @steps.push({"op" => :silu, "x" => x, "z" => z})
    z

  -> add(x, y)
    z = node(@slices[x], @nw[x], @nh[x])
    @steps.push({"op" => :add, "x" => x, "y" => y, "z" => z})
    z

  -> half(x)
    w = @nw[x] / 2
    h = @nh[x] / 2
    z = node(@slices[x], w, h)
    c = @slices[x] * @batch
    @steps.push({"op" => :half, "x" => x, "z" => z, "S" => shape(w, h, c, c, 0, 1, 4), "G" => [shape(w, h, c, c, 0, 1, 4), shape(w, h, c, c, 1, 1, 4)]})
    z

  -> double(x)
    w = @nw[x]
    h = @nh[x]
    z = node(@slices[x], w * 2, h * 2)
    c = @slices[x] * @batch
    @steps.push({"op" => :double, "x" => x, "z" => z, "S" => shape(w, h, c, c, 0, 1, 1), "G" => [shape(w, h, c, c, 0, 1, 1), shape(w, h, c, c, 1, 1, 1)]})
    z

  # x + conv(silu(conv(silu(x)))), the second conv starting at zero
  -> residual(x)
    c = @slices[x] * 4
    add(x, conv(silu(conv(silu(x), c, ~1.0)), c, ~0.0))

  -> forward
    i = 0
    while i < @steps.size
      s = @steps[i]
      z = s["z"]
      n = count(z)
      op = s["op"]
      if op == :conv
        run("cn_conv", [@val[s["x"]], s["k"]["W"], s["k"]["B"], @val[z], s["S"]], n)
      elsif op == :silu
        run("cn_silu", [@val[s["x"]], @val[z]], n)
      elsif op == :add
        run("cn_add", [@val[s["x"]], @val[s["y"]], @val[z]], n)
      elsif op == :half
        run("cn_half", [@val[s["x"]], @val[z], s["S"]], n)
      else
        run("cn_double", [@val[s["x"]], @val[z], s["S"]], n)
      i += 1

  # from the gradient already written at node `last` to the gradient of every weight
  -> backward(last)
    seen = {}
    seen[last] = 1
    i = @steps.size - 1
    while i >= 0
      s = @steps[i]
      i -= 1
      z = s["z"]
      next if seen[z] == nil
      x = s["x"]
      a = seen[x] == nil ? 0 : 1
      op = s["op"]
      if op == :conv
        k = s["k"]
        run("cn_wgrad", [@val[x], @grad[z], k["part"], s["S"]], k["entries"] * @batch)
        run("cn_wsum", [k["part"], k["dW"], s["S"]], k["entries"])
        run("cn_brow", [@grad[z], k["rows"], s["S"]], @batch * k["oc"] * @nh[z])
        run("cn_bsum", [k["rows"], k["dB"], s["S"]], k["oc"])
        if x > 0                                    # node 0 is the input: nobody needs its gradient
          run("cn_transpose", [k["W"], k["WT"], s["S"]], k["entries"])
          run("cn_conv", [@grad[z], k["WT"], k["B"], @grad[x], s["G"][a]], count(x))
      elsif op == :silu
        run("cn_silu_back", [@val[x], @grad[z], @grad[x], a], count(x))
      elsif op == :add
        run("cn_pass", [@grad[z], @grad[x], a], count(x))
        y = s["y"]
        run("cn_pass", [@grad[z], @grad[y], seen[y] == nil ? 0 : 1], count(y))
        seen[y] = 1
      elsif op == :half
        run("cn_double", [@grad[z], @grad[x], s["G"][a]], count(x))
      else
        run("cn_half", [@grad[z], @grad[x], double_back(s, a)], count(x))
      seen[x] = 1

  # the gradient of a repeat is the plain sum of the four
  -> double_back(s, a)
    if s["R"] == nil
      x = s["x"]
      c = @slices[x] * @batch
      s["R"] = [shape(@nw[x], @nh[x], c, c, 0, 1, 1), shape(@nw[x], @nh[x], c, c, 1, 1, 1)]
    s["R"][a]

  # limit: the longest gradient let through unscaled
  -> adam(rate, ema, limit)
    @t += 1
    if @clip == nil
      @clip = metal_buffer(@dev, 8)
      @squares = metal_buffer(@dev, (@params / 1024 + 2 * @weights.size) * 4)
    at = 0
    @weights.each -> (k)
      [["dW", k["n"]], ["dB", k["b"]]].each -> (g)
        c = (g[1] + 1023) / 1024
        run("cn_square", [k[g[0]], @squares, g[1], at], c)
        at += c
    run("cn_clip", [@squares, @clip, at, limit], 1)
    f = metal_buffer(@dev, 16)
    a = ~1.0 - Math.exp(@t.to_f * Math.log(~0.9))
    b = ~1.0 - Math.exp(@t.to_f * Math.log(~0.99))
    [rate, ~1.0 / a, ~1.0 / b, ~0.00000001].each_with_index -> (v, i) metal_buffer_write_f32(f, i, v)
    # early on the average follows the weights closely
    e = @t.to_f / (@t.to_f + ~10.0)
    e = ema if e > ema
    @weights.each -> (k)
      run("cn_adam", [k["W"], k["dW"], k["mW"], k["vW"], k["eW"], f, e, @clip], k["n"])
      run("cn_adam", [k["B"], k["dB"], k["mB"], k["vB"], k["eB"], f, e, @clip], k["b"])
    @spent = f                                      # alive until the batch it is used in has run

  # length of the last gradient, before the limit
  -> gradient_length
    metal_buffer_read_f32(@clip, 1)

  # the averaged weights (a net made with training = false holds only plain ones)
  -> save(path)
    a = f32[@params]
    at = 0
    @weights.each -> (k)
      at = conv_net_put(a, at, metal_buffer_view(k[@training ? "eW" : "W"], -32, k["n"]), k["n"])
      at = conv_net_put(a, at, metal_buffer_view(k[@training ? "eB" : "B"], -32, k["b"]), k["b"])
    b = metal_buffer_for(@dev, a)
    File.write_bytes(path, metal_buffer_view(b, 8, @params * 4))

  -> load(path)
    m = File.mmap(path)
    a = m.as_f32
    raise "conv_net: [path] holds [a.size] weights, this net has [@params]" if a.size != @params
    at = 0
    @weights.each -> (k)
      at = conv_net_get(a, at, metal_buffer_view(k["W"], -32, k["n"]), k["n"])
      at = conv_net_get(a, at, metal_buffer_view(k["B"], -32, k["b"]), k["b"])
    if @training
      @weights.each -> (k)
        run("cn_copy", [k["W"], k["eW"]], k["n"])
        run("cn_copy", [k["B"], k["eB"]], k["b"])

  # one weight's value and gradient, for checking the gradients by finite differences
  -> peek(conv_index, which, i)
    metal_buffer_read_f32(@weights[conv_index][which], i)

  -> poke(conv_index, which, i, v)
    metal_buffer_write_f32(@weights[conv_index][which], i, v)

  -> convs
    @weights.size

  -> weight_count(conv_index)
    @weights[conv_index]["n"]

-> conv_net_put(a, at, b, n) (f32[] i64 f32[] i64) i64
  i = 0 ## i64
  while i < n
    a[at + i] = b[i]
    i += 1
  at + n

-> conv_net_get(a, at, b, n) (f32[] i64 f32[] i64) i64
  i = 0 ## i64
  while i < n
    b[i] = a[at + i]
    i += 1
  at + n
