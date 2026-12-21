# Exercise the same action dispatch as the sidebar and keyboard at
# minimum window size. Use independent chart slots and recovery storage.
use ../game/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Causeway",1024,680,true)
begin
  root = "build/lamp-controls-"+Random.uuid.to_s
  game = Tidelight:App.new("assets",root,true)
  begin
    Tidelight:Optics.editor(game,"assets")
    editor = game.session.editor
    scene = game.coast.scene
    layer = game.coast.lighting.layer
    original = editor.level.encode
    game.frame("build/optics-compact.png")
    raise "Split" if scene.local_shadows.boundary != 512 || !game.hud.lamp_solo
    game.act("lamp_depth")
    game.frame("build/optics-depth.png")
    raise "Depth changed chart" if !game.hud.lamp_depth || editor.level.encode != original
    raise "Invalid source" if scene.lamp_panorama(-1,0,0,128,64) || scene.lamp_panorama(scene.local_shadows.masks.size,0,0,128,64)
    game.act("lamp-7")
    raise "Adjust size" if editor.lamp.size != 3 || scene.light_grid.spreads[9] != 2 || layer.size_edits != 1
    draft = editor.level.encode
    raise "Backup" if File.read(root+"/recovery.isle") != draft
    game.act("undo")
    raise "Undo" if game.hud.lamp_depth || game.hud.lamp_solo || editor.level.encode != original || scene.light_grid.spreads[9] != ~3.5
    game.act("redo")
    raise "Redo" if editor.level.encode != draft || scene.light_grid.spreads[9] != 2
    editor.target(215)
    game.act("lamp_solo")
    game.act("lamp_depth")
    game.act("lighting")
    raise "Day" if game.hud.lamp_depth || game.hud.lamp_solo || layer.channel(215) != 0
    game.act("lamp_solo")
    raise "Inactive solo" if game.hud.lamp_solo
    game.act("lamp+7")
    game.act("lamp-5")
    raise "Re-enabled" if layer.channel(215) != 16 || scene.light_grid.spreads[0] != ~3.5
    game.act("lamp_solo")
    game.act("lighting")
    game.act("lighting")
    game.frame()
    raise "Reindex" if game.hud.selected_channel != 25 || !game.hud.lamp_solo || scene.light_grid.spreads[9] != ~3.5
    game.act("lamp_depth")
    game.act("test")
    game.frame()
    raise "Playtest" if game.session.mode != "test" || game.hud.lamp_depth || game.hud.lamp_solo || game.hud.lamp_split || scene.local_shadows.soft_radius != 0
    << "PASS minimum window, sidebar changes, recovery, undo, redo, inactive edits, clock reindexing and playtest isolation"
  ensure
    game.coast.scene.close
ensure
  ccall("w_tu_close")
