use ../game/app

# The left ship alone gets the test fragment. Count its color in the final
# framebuffer to catch leaks through shared model materials and slot reuse.
-> marked(pixels,width,height,side,low,high) (u8[] i64 i64 i64 i64 i64) i64
  count = 0
  y = 0
  while y < height
    x = side * width / 2
    while x < (side+1)*width / 2
      offset = 4*(y*width+x)
      if pixels[offset] > low && pixels[offset] <= high && pixels[offset+1] < 8 && pixels[offset+2] > low && pixels[offset+2] <= high
        count += 1
      x += 1
    y += 1
  count

-> photo(app,name)
  path = "build/surface-" + name + ".png"
  app.camera.reset(~3.0,~2.0,~4.0)
  app.camera.turn(-app.camera.yaw)
  app.camera.tilt(~0.43)
  app.scenery.animate(~0.0)
  ccall("w_tu_begin",0x11263aff)
  app.coast.draw(~0.0)
  ok = ccall("w_tu_capture",path)
  ccall("w_tu_end")
  raise "frame" if !ok
  File.binread(path)

raise "window" if !ccall("w_tu_open","Surface authoring",1280,720,true)
begin
  root = "build/surface-library-" + Random.uuid.to_s
  File.mkdir_p(root)
  app = Tidelight:App.new("assets",root + "/artist",true)
  app.act("edit")
  e = app.session.editor
  chart = Tidelight:Island.new(7,5,3)
  7.times ->(i) chart.grid.tiles[i] = "g"
  chart.grid.tiles[0] = "H"
  chart.grid.tiles[6] = "B"
  e.replace(chart)
  app.drop("assets/models/cutter.obj")
  app.inspection("place")
  app.act("size+")
  app.place(16)
  app.place(18)
  app.act("select")
  app.place(16)
  app.frame()
  original = photo(app,"original")
  raise "initial batch" if app.scenery.assets.size != 1 || app.scenery.groups.size != 1
  sample = root + "/Violet.png"
  Raster.new(4,4,0xff00ff).write_png(sample)
  fragment = root + "/pass.frag"
  File.write(fragment,"#version 330\nin vec2 fragTexCoord;\nuniform sampler2D texture0;\nout vec4 finalColor;\nvoid main(){finalColor=texture(texture0,fragTexCoord);}\n")
  app.drop(sample)
  app.inspector.open(fragment)
  checked = app.inspector.source
  File.write(fragment,checked + "// changed after preview\n")
  app.inspection("apply")
  raise "unseen code" if app.inspector == nil || e.surface != nil
  File.write(fragment,checked)
  app.inspection("apply")
  raise "selected surface" if app.inspector != nil || e.selected != 16 || e.level.props[18].surface != nil
  raise "shared model" if app.scenery.assets.size != 1 || app.scenery.groups.size != 2
  key = e.surface.key
  first = photo(app,"selected")
  # Check the unprocessed texture exactly as before. Enhanced rendering
  # compresses a unit channel to 0.934 before dithering (about 238/255).
  app.coast.graphics.change(0)
  image = png_decode(photo(app,"standard"))
  left = marked(image.rgba,image.width,image.height,0,245,255)
  right = marked(image.rgba,image.width,image.height,1,245,255)
  raise "wrong pixels [left] / [right]" if left < 1000 || right != 0
  app.coast.graphics.change(0)
  enhanced = png_decode(first)
  graded = marked(enhanced.rgba,enhanced.width,enhanced.height,0,228,241)
  leaked = marked(enhanced.rgba,enhanced.width,enhanced.height,1,228,255)
  raise "wrong enhanced pixels [graded] / [leaked]" if graded < 1000 || leaked != 0
  << "PASS [graded] tone-mapped pixels on the custom ship, none on the neighbor"
  app.act("inspect_surface")
  raise "lost shader" if !app.inspector.custom || app.inspector.effect == nil
  app.inspection("close")
  app.act("undo")
  raise "leftover settings" if photo(app,"undone") != original || app.scenery.surfaces.slots.size != 0
  app.act("redo")
  raise "redo" if photo(app,"redone") != first
  app.place(16)
  app.act("move")
  app.place(15)
  app.act("undo")
  raise "relocation" if photo(app,"returned") != first
  app.act("export")
  bundle = app.session.last_export
  File.delete(sample)
  File.delete(fragment)
  receiver = Tidelight:App.new("assets",root + "/player",true)
  receiver.act("edit")
  receiver.drop(bundle + "/chart.isle")
  receiver.frame()
  surfaces = receiver.scenery.surfaces
  fallback = photo(receiver,"fallback")
  raise "automatic activation" if surfaces.missing != 0 || surfaces.enabled?(key) || fallback == first || fallback == original
  raise "portable selection" if receiver.session.level.props[16].surface.key != key
  receiver.act("objects")
  receiver.act("select")
  receiver.place(16)
  before = receiver.session.level.encode
  receiver.act("inspect_surface")
  raise "implicit preview" if receiver.inspector.custom || receiver.inspector.effect != nil
  receiver.inspection("apply")
  raise "lost reference" if receiver.session.level.encode != before
  receiver.act("review_surface")
  raise "wrong material" if receiver.review.key != key
  receiver.frame("build/shader-review.png")
  local = receiver.session.library.folder(key) + "/surface.fs"
  File.write(local,checked + "// changed after review\n")
  receiver.act("enable")
  raise "file changed" if receiver.review.error == "" || surfaces.enabled?(key)
  File.write(local,checked)
  receiver.act("back")
  receiver.act("menu")
  receiver.act("review")
  receiver.act("enable")
  raise "portable rendering" if !surfaces.enabled?(key) || photo(receiver,"recipient") != first
  receiver.act("disable")
  raise "revoke" if surfaces.enabled?(key) || photo(receiver,"disabled") != fallback
  receiver.act("enable")
  receiver.act("back")
  receiver.act("menu")
  raise "changed chart" if receiver.session.level.encode != before
  << "PASS stock fallback, source changes after preview and review, activation and revocation"
  receiver.act("original")
  raise "restore model" if photo(receiver,"restored") != original
  << "PASS one model, two finishes, [left] custom-shaded pixels, [right] on neighbor, matching exported frame"
  # A fresh set of UVs and box projection must produce different samples
  # on the palette-mapped cutter. Exercise shader retirement on slot reuse.
  receiver.drop("assets/models/cutter.png")
  receiver.inspection("apply")
  uv = photo(receiver,"uv")
  receiver.act("box")
  box = photo(receiver,"box")
  raise "projection" if box == uv
  receiver.act("tile+")
  raise "tiling" if photo(receiver,"scaled") == box
  receiver.act("uv")
  receiver.act("blend-")
  raise "strength" if receiver.session.editor.surface.strength != 90
  receiver.act("inspect_surface")
  receiver.inspector.cycle_repeat
  receiver.inspection("apply")
  style = receiver.session.editor.surface
  raise "reapply" if style.tile != 200 || style.strength != 90 || style.projection != "uv"
  receiver.act("blend")
  receiver.act("alpha-")
  receiver.act("sides")
  receiver.frame("build/alpha-panel.png")
  style = receiver.session.editor.surface
  raise "transparency" if !style.two_sided || style.amount != 55 || receiver.coast.scene.transparent != 1
  translucent = photo(receiver,"translucent")
  receiver.act("alpha-")
  raise "opacity ignored" if photo(receiver,"lighter") == translucent
  receiver.act("opaque")
  photo(receiver,"opaque")
  raise "opaque" if receiver.coast.scene.transparent != 0
  receiver.act("mask")
  style = receiver.session.editor.surface
  raise "cutout" if style.amount != 50 || !style.two_sided
  << "PASS surface panel modes, opacity and two-sided face selection"
  # Lost files must not push a bad material into history.
  shader = receiver.session.library.folder(key) + "/surface.fs"
  source = File.read(shader)
  File.delete(shader)
  before = receiver.session.editor.past.size
  receiver.act("surface_next")
  raise "unavailable material" if receiver.session.editor.past.size != before || receiver.session.editor.surface.signature != style.signature
  File.write(shader,source)
  receiver.act("surface_next")
  raise "switch shader" if photo(receiver,"switched") != first
  receiver.act("new")
  receiver.act("terrain")
  raise "asset lifetime" if receiver.scenery.assets.size != 0 || receiver.scenery.surfaces.slots.size != 0
  << "PASS UV and triplanar sampling, tiling, shader reuse and resource retirement"
  # More than the former 128 groups. Each mill has separate moving sails.
  many = Tidelight:Island.new(15,15,5)
  180.times ->(i)
    surface = Tidelight:Surface.new(key,i+25)
    many.props[i] = Tidelight:Prop.new("mill",0,100,0,0,0,surface)
  receiver.session.editor.replace(many)
  receiver.rebuild
  raise "variant sharing" if receiver.scenery.groups.size != 180 || receiver.scenery.surfaces.slots.size != 1
  photo(receiver,"many")
  receiver.act("new")
  raise "variant release" if receiver.scenery.groups.size != 0 || receiver.scenery.surfaces.slots.size != 0
  << "PASS 360 animated instance groups sharing one material"
ensure
  ccall("w_tu_close")
