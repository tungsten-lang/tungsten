in Tureal

+ Hud
  ro :w, :h, :mx, :my, :click, :held
  ro :controls, :gamepad

  -> new
    if File.file?("/System/Library/Fonts/Supplemental/Georgia.ttf")
      dir = "/System/Library/Fonts/Supplemental/"
      names = ["Arial.ttf", "Arial Bold.ttf", "Georgia.ttf", "Courier New Bold.ttf"]
    else
      dir = "/usr/share/fonts/truetype/dejavu/"
      bundled = ccall("w_tu_dir") + "assets/fonts/"
      dir = bundled if File.file?(bundled + "DejaVuSans.ttf")
      names = ["DejaVuSans.ttf", "DejaVuSans-Bold.ttf", "DejaVuSerif.ttf", "DejaVuSansMono.ttf"]
    names.each_with_index ->(name, i)
      ccall("w_tu_font", i, dir + name, i == 2 ? 60 : 32)
    read()

  -> read(scripted = false)
    @gamepad = false
    @w = ccall("w_tu_width")
    @h = ccall("w_tu_height")
    @mx = scripted ? -1 : ccall("w_tu_mouse_x")
    @my = scripted ? -1 : ccall("w_tu_mouse_y")
    @click = !scripted && ccall("w_tu_click", 0)
    @held = !scripted && ccall("w_tu_held", 0)

  # Coordinates stay local to the HUD. No system pointer warp is needed.
  -> point(@mx,@my,@click,@held)
    @gamepad = true
    modal()

  -> modal
    @controls = [] if @gamepad

  -> inside(x, y, w, h)
    @mx >= x && @mx < x + w && @my >= y && @my < y + h

  -> text(x, y, s, size, color, font = 0, tracking = 0)
    ccall("w_tu_text", font, s, x, y, size, tracking, color)

  -> measure(s,size,font = 0,tracking = 0)
    ccall("w_tu_text_width",font,s,size,tracking)

  -> centered(x,y,s,size,color,font = 0,tracking = 0)
    text(x-measure(s,size,font,tracking) / 2,y,s,size,color,font,tracking)

  -> triangle(ax,ay,bx,by,cx,cy,color)
    ccall("w_tu_triangle_2d",ax,ay,bx,by,cx,cy,color)

  -> cap(x, y, s, color = 0x99c4c6ff)
    text(x, y, s, 14, color, 1, 2)

  -> box(x, y, w, h, color)
    ccall("w_tu_box", x, y, w, h, color)

  -> line(x, y, a, b, thickness, color)
    ccall("w_tu_line", x, y, a, b, thickness, color)

  -> disk(x, y, r, color)
    ccall("w_tu_disk", x, y, r, color)

  -> diamond(x,y,r,color)
    line(x-r,y,x,y-r,2,color)
    line(x,y-r,x+r,y,2,color)
    line(x+r,y,x,y+r,2,color)
    line(x,y+r,x-r,y,2,color)

  -> panel(x,y,w,h)
    box(x + 3,y + 5,w,h,0x00152350)
    box(x,y,w,h,0x0b2532f5)
    box(x,y,w,1,0x82afaf99)

  # Each map point sums the refreshed entries of one column of probes.
  # Logarithmic bands keep the outermost rays of small edits visible.
  -> grouped(count)
    digits = count.to_s
    i = digits.size-3
    while i > 0
      digits = digits.slice(0,i)+","+digits.slice(i,digits.size-i)
      i -= 3
    digits

  -> path_panel(field,x,y)
    return if !field.using_paths
    palette = [0x142c37ff,0x205264ff,0x287f84ff,0x63c7abff,0xe5ca73ff,0xff904dff]
    box(x,y,386,186,0x06131df2)
    box(x,y,386,2,0xffcd81ff)
    change = field.last_change
    box(x+18,y+21,144,144,change == nil ? palette[5] : palette[0])
    if change != nil
      change.spans.each ->(s)
        n = s[3]
        band = n < 4 ? 1 : (n < 16 ? 2 : (n < 64 ? 3 : (n < 256 ? 4 : 5)))
        box(x+18+s[0]*3,y+21+s[1]*3,s[2]*3,3,palette[band])
    a = x+182
    cap(a,y+21,"LAST PATH UPDATE",0xffcd81ff)
    percent = (field.last_update*~10000.0 / field.path_count).round
    text(a-1,y+42,"[percent / 100].[percent%100 < 10 ? "0" : ""][percent%100]%",33,0xfff4daff,2)
    text(a,y+85,"[field.last_update] / [field.path_count]",15,0xbfe6e4ff,3)
    palette.each_with_index ->(color,j) box(a+31*j,y+119,29,7,color)
    text(a,y+135,"0",14,0xbfe6e4ff,1)
    text(a+35,y+135,"per column",14,0xbfe6e4ff)
    text(a+147,y+135,"256+",14,0xbfe6e4ff,1)

  -> button(x,y,w,h,s,chosen = false,size = 18)
    @controls.push([x+w / 2,y+h / 2,s,chosen,x,y,w,h]) if @gamepad
    over = inside(x,y,w,h)
    bg = chosen ? 0xf8c869ff : 0x1c4250ff
    bg = chosen ? 0xffdf95ff : 0x32606aff if over
    box(x,y,w,h,bg)
    text(x + (size < 18 ? 8 : 12),y + (h - size) / 2,s,size,chosen ? 0x152e38ff : 0xfff7e4ff,1)
    over && @click
