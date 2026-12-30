# scorecanvas.w: the ScoreCanvas class of ~/arranger/lib/arranger/engrave.w, copied unchanged 2026-12-26 (that file needs the whole arranger).
+ ScoreCanvas
  -> new(min_w = 1600, min_h = 512)
    if $sc_font_reg == nil
      $sc_font_reg = 1
      home = Env.get("HOME", "")
      if File.exist?(home + "/Library/Fonts/Bravura.otf")
        Canvas.register_font(home + "/Library/Fonts/Bravura.otf")
      elsif File.exist?("/Library/Fonts/Bravura.otf")
        Canvas.register_font("/Library/Fonts/Bravura.otf")
    @cv = nil
    @cw = 0
    @ch = 0
    @stride = 0
    @min_w = min_w
    @min_h = min_h
    @cols = {}
    @rgba_cols = {}
    @seg_xy = f64[8192]
    @seg_n = 0
    @seg_w = ~0.0
    @seg_col = ""
    @seg_alpha = ~1.0
    @sm_cps = i64[2048]
    @sm_xy = f64[4096]
    @sm_n = 0
    @sm_size = ~0.0
    @sm_col = ""
    @sm_alpha = ~1.0
    @poly_pts = f64[8]
    @sm_digs = []
    d = 0
    while d < 10
      @sm_digs.push((0xE080 + d).chr)
      d += 1
    @sm_dyns = []
    d = 0
    while d < 7
      @sm_dyns.push((0xE520 + d).chr)
      d += 1

  -> sc_col(col, alpha)
    if col == nil || col == "none"
      return nil
    c = nil
    if @cols.has_key?(col)
      c = @cols[col]
    elsif col.starts_with?("#")
      c = Color.hex(col)
      @cols[col] = c
    else
      return col
    if alpha >= ~0.998
      return c
    ai = (alpha * ~255.0).round.to_i
    if ai < 0
      ai = 0
    if ai > 255
      ai = 255
    Color.rgba(c.r, c.g, c.b, ai)

  -> close
    if @cv != nil
      @cv.close
      @cv = nil
      @cw = 0
      @ch = 0
      @stride = 0
    0

  # (2026-11-30) draw onto a canvas this ScoreCanvas does not own: a page of a PDF Canvas (print.w). Only the drawing calls,
  # push_*/pop_state and flush_all are used then (begin_strip / finish_* are for its own bitmap); the owner closes the canvas.
  -> attach(cv)
    @cv = cv
    @cw = 0
    @ch = 0
    @stride = 0
    @seg_n = 0
    @sm_n = 0
    0

  -> begin_strip(w, h, bg_hex)
    if @cv == nil || w > @cw || h > @ch
      if @cv != nil
        @cv.close
      nw = w > @cw ? w : @cw
      nh = h > @ch ? h : @ch
      if nw < @min_w
        nw = @min_w
      if nh < @min_h
        nh = @min_h
      @cv = Canvas.new(nw, nh)
      @cw = nw
      @ch = nh
      @stride = @cv.stride
    @seg_n = 0
    @sm_n = 0
    @cv.reset
    @cv.save
    @cv.clip_rect(~0.0, ~0.0, w + ~0.0, h + ~0.0)
    if bg_hex != nil && bg_hex.starts_with?("#") && bg_hex.size == 7
      rv = 0
      if @rgba_cols.has_key?(bg_hex)
        rv = @rgba_cols[bg_hex]
      else
        rv = px_rgba(bg_hex)
        @rgba_cols[bg_hex] = rv
      px_fill(@cv.data_pointer, @stride, w, h, rv)
    elsif bg_hex == nil
      # (2026-12-01, Erik: "what's going on in that tooltip?") a transparent strip starts empty: painting a transparent rect
      # over the last panel drawn on this shared canvas left it showing (a gloss over the previous gloss's words)
      px_fill(@cv.data_pointer, @stride, w, h, 0)
    else
      @cv.rect(~0.0, ~0.0, w + ~0.0, h + ~0.0, {fill: sc_col(bg_hex, ~1.0), stroke: "none"})
    0

  -> flush_seg
    if @seg_n <= 0
      return 0
    n = @seg_n
    @seg_n = 0
    c = sc_col(@seg_col, @seg_alpha)
    if c != nil && @seg_w > ~0.0
      @cv.segments(@seg_xy, n, c, @seg_w)
    0

  -> flush_sm
    if @sm_n <= 0
      return 0
    n = @sm_n
    @sm_n = 0
    c = sc_col(@sm_col, @sm_alpha)
    if c != nil && @sm_size > ~0.0
      @cv.glyphs(@sm_cps, @sm_xy, n, "Bravura", @sm_size, c)
    0

  -> flush_all
    flush_seg()
    flush_sm()
    0

  -> seg(x0, y0, x1, y1, w, col, alpha)
    if alpha < ~0.003 || w <= ~0.0 || col == "none"
      return 0
    if @sm_n > 0 && (@sm_col != col || @sm_alpha < ~0.999 || alpha < ~0.999)
      flush_sm()
    if @seg_n > 0 && (@seg_w != w || @seg_col != col || @seg_alpha != alpha || @seg_n >= 2048)
      flush_seg()
    if @seg_n == 0
      @seg_w = w + ~0.0
      @seg_col = col
      @seg_alpha = alpha + ~0.0
    o = @seg_n * 4
    @seg_xy[o] = x0 + ~0.0
    @seg_xy[o + 1] = y0 + ~0.0
    @seg_xy[o + 2] = x1 + ~0.0
    @seg_xy[o + 3] = y1 + ~0.0
    @seg_n += 1
    0

  -> sm_hex(x, y, size, cp, col, alpha)
    if alpha < ~0.003 || size <= ~0.0 || col == "none"
      return 0
    if @seg_n > 0 && (@seg_col != col || @seg_alpha < ~0.999 || alpha < ~0.999)
      flush_seg()
    if @sm_n > 0 && (@sm_size != size || @sm_col != col || @sm_alpha != alpha || @sm_n >= 2048)
      flush_sm()
    if @sm_n == 0
      @sm_size = size + ~0.0
      @sm_col = col
      @sm_alpha = alpha + ~0.0
    @sm_cps[@sm_n] = sc_hex_cp(cp)
    o = @sm_n * 2
    @sm_xy[o] = x + ~0.0
    @sm_xy[o + 1] = y + ~0.0
    @sm_n += 1
    0

  -> sm_digits(cx, y, size, ds, col, alpha)
    flush_all()
    if alpha < ~0.003 || col == "none"
      return 0
    bs = ds.bytes
    t = ""
    k = 0
    while k < bs.size
      idx = bs[k] - 48
      if idx >= 0 && idx < 10
        t = t + @sm_digs[idx]
      k += 1
    @cv.text(cx, y, t, {size: size, family: "Bravura", fill: sc_col(col, alpha), anchor: "middle"})
    0

  -> sm_dyn(x, y, size, idxs, col, alpha)
    flush_all()
    if alpha < ~0.003 || col == "none"
      return 1
    t = ""
    k = 0
    while k < idxs.size
      t = t + @sm_dyns[idxs[k]]
      k += 1
    @cv.text(x, y, t, {size: size, family: "Bravura", fill: sc_col(col, alpha), anchor: "middle"})
    1

  -> poly4(ax, ay, bx, by, cx, cy, dx, dy, col, alpha)
    flush_all()
    if alpha < ~0.003 || col == "none"
      return 0
    @poly_pts[0] = ax + ~0.0
    @poly_pts[1] = ay + ~0.0
    @poly_pts[2] = bx + ~0.0
    @poly_pts[3] = by + ~0.0
    @poly_pts[4] = cx + ~0.0
    @poly_pts[5] = cy + ~0.0
    @poly_pts[6] = dx + ~0.0
    @poly_pts[7] = dy + ~0.0
    @cv.polygon(@poly_pts, {fill: sc_col(col, alpha), stroke: "none"})
    0

  -> rect(x, y, w, h, opts = {})
    flush_all()
    @cv.rect(x, y, w, h, opts)
    0

  -> circle(cx, cy, r, opts = {})
    flush_all()
    @cv.circle(cx, cy, r, opts)
    0

  -> line(x1, y1, x2, y2, opts = {})
    if !opts.has_key?(:dash) && !opts.has_key?(:linecap) && !opts.has_key?(:blend)
      col = opts.has_key?(:stroke) ? opts[:stroke] : "#000000"
      w = opts.has_key?(:width) ? opts[:width] : ~1.0
      alpha = opts.has_key?(:stroke_opacity) ? opts[:stroke_opacity] : (opts.has_key?(:opacity) ? opts[:opacity] : ~1.0)
      return seg(x1 + ~0.0, y1 + ~0.0, x2 + ~0.0, y2 + ~0.0, w + ~0.0, col, alpha + ~0.0)
    flush_all()
    @cv.line(x1, y1, x2, y2, opts)
    0

  -> path(d, opts = {})
    flush_all()
    @cv.path(d, opts)
    0

  -> text(x, y, s, opts = {})
    flush_all()
    @cv.text(x, y, s, opts)
    0

  -> push_translate(dx, dy)
    flush_all()
    @cv.save
    if dx != ~0.0 || dy != ~0.0
      @cv.translate(dx, dy)
    0

  -> push_clip(x, y, w, h)
    flush_all()
    @cv.save
    @cv.clip_rect(x + ~0.0, y + ~0.0, w + ~0.0, h + ~0.0)
    0

  -> draw_image_rounded(path, x, y, w, h, r)
    flush_all()
    @cv.save
    @cv.begin_path
    @cv.add_round_rect(x + ~0.0, y + ~0.0, w + ~0.0, h + ~0.0, r + ~0.0, r + ~0.0)
    @cv.clip
    @cv.image(path, x + ~0.0, y + ~0.0, w + ~0.0, h + ~0.0, {fit: :slice})
    @cv.restore
    0

  -> pop_state
    flush_all()
    @cv.restore
    0

  -> finish_to_surf(st, sf, w, h)
    flush_all()
    @cv.restore
    px_copy_swz(@cv.data_pointer, @stride, surf_data(st, sf), surf_stride(st, sf), w, h)
    0

  -> finish_to_addr(dst, dstride, w, h)
    flush_all()
    @cv.restore
    px_copy_swz(@cv.data_pointer, @stride, dst, dstride, w, h)
    0
