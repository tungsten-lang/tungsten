use ../game/graphics_settings

path = "build/graphics-"+Random.uuid.to_s
settings = Tidelight:GraphicsSettings.new(path)
raise "defaults" if !settings.enhanced || settings.shadow != 2048 || !settings.contact
settings.change(4,-1)
settings.change(4,-1)
settings.change(4,-1)
raise "backwards" if settings.shadow != 4096
settings.change(4)
raise "wrap" if settings.shadow != 512
settings.change(1)
settings.change(3)
settings.change(0)
raise "default local" if settings.local != 128
settings.change(5)
settings.change(5)
raise "local off" if settings.local != 0
settings.change(5,-1)
raise "missing indirect" if !settings.indirect
settings.change(6)
settings.change(7,-1)
settings.change(8)
settings.change(9)
raise "Default resolution" if settings.percent != 100
settings.change(10)
settings.save
raise "Auto scale" if Tidelight:GraphicsSettings.new(path).percent != 0
settings.change(10)
settings.save
raise "Fast scale" if Tidelight:GraphicsSettings.new(path).percent != -1
File.write(path+"/graphics.cfg","VIDEO8 1 0 1 1 1024 64 1 3 1 1 -1 1 0")
raise "Fast mode in old settings" if Tidelight:GraphicsSettings.new(path).error == ""
File.write(path+"/graphics.cfg","VIDEO9 1 0 1 1 1024 64 1 3 1 1 -2 1 0")
raise "Unknown scale" if Tidelight:GraphicsSettings.new(path).error == ""
settings.change(10)
raise "Resolution wrap" if settings.percent != 50
settings.change(10,2)
raise "Soft sunlight default" if settings.soft_sun
raise "Soft lamps default" if settings.soft_lamps
settings.change(12)
settings.change(11)
settings.save
loaded = Tidelight:GraphicsSettings.new(path)
raise "Sunlight preference" if !loaded.soft_sun
raise "Lamp preference" if !loaded.soft_lamps
File.write(path+"/graphics.cfg","VIDEO7 1 0 1 1 1024 64 1 3 1 1 67 1")
seventh = Tidelight:GraphicsSettings.new(path)
raise "Seventh profile" if seventh.error != "" || !seventh.soft_sun || seventh.soft_lamps
File.write(path+"/graphics.cfg","VIDEO8 1 0 1 1 1024 64 1 3 1 1 67 1 2")
bad_lamps = Tidelight:GraphicsSettings.new(path)
raise "Bad lamps" if bad_lamps.error == "" || bad_lamps.soft_lamps || bad_lamps.soft_sun || bad_lamps.percent != 100
File.write(path+"/graphics.cfg","VIDEO6 1 0 1 1 1024 64 1 3 1 1 67")
sixth = Tidelight:GraphicsSettings.new(path)
raise "Sixth profile" if sixth.error != "" || sixth.soft_sun || sixth.percent != 67
File.write(path+"/graphics.cfg","VIDEO7 1 0 1 1 1024 64 1 3 1 1 67 2")
bad_sun = Tidelight:GraphicsSettings.new(path)
raise "Bad sunlight" if bad_sun.error == "" || bad_sun.soft_sun || bad_sun.percent != 100
raise "Temporal preference" if loaded.percent != 75 || !loaded.temporal || loaded.bounces != 4 || !loaded.skylight
File.write(path+"/graphics.cfg","VIDEO4 1 0 1 1 1024 64 1 3 1")
old = Tidelight:GraphicsSettings.new(path)
raise "Fourth profile" if old.error != "" || old.skylight || old.bounces != 3 || !old.temporal
File.write(path+"/graphics.cfg","VIDEO5 1 0 1 1 1024 64 1 3 1 1")
native = Tidelight:GraphicsSettings.new(path)
raise "Fifth profile" if native.error != "" || !native.skylight || native.percent != 100
File.write(path+"/graphics.cfg","VIDEO6 1 0 1 1 1024 64 1 3 1 1 250")
bad_scale = Tidelight:GraphicsSettings.new(path)
raise "Bad scale" if bad_scale.error == "" || bad_scale.percent != 100 || bad_scale.skylight
File.write(path+"/graphics.cfg","VIDEO5 1 0 1 1 1024 64 1 3 1 2")
raise "Bad sky" if Tidelight:GraphicsSettings.new(path).error == ""
loaded.change(7)
raise "Light wrap" if loaded.bounces != 1
raise "indirect persistence" if loaded.indirect
raise "saved local" if loaded.local != 256
raise "storage" if loaded.enhanced || loaded.reflections || !loaded.contact || loaded.bloom || loaded.shadow != 512
loaded.change(0)
raise "retention" if !loaded.enhanced || loaded.reflections || loaded.bloom
File.write(path+"/graphics.cfg","VIDEO3 1 0 1 1 1024 64 1")
legacy = Tidelight:GraphicsSettings.new(path)
raise "Third profile" if legacy.error != "" || legacy.temporal || legacy.bounces != 1 || !legacy.indirect
["VIDEO4 1 0 1 1 1024 64 1 0 1","VIDEO4 1 0 1 1 1024 64 1 2 2"].each ->(bad)
  File.write(path+"/graphics.cfg",bad)
  raise "Invalid controls" if Tidelight:GraphicsSettings.new(path).error == ""
File.write(path+"/graphics.cfg","VIDEO1 1 0 1 1 1024")
legacy = Tidelight:GraphicsSettings.new(path)
raise "previous profile" if legacy.error != "" || legacy.shadow != 1024 || legacy.reflections || legacy.local != 128
File.write(path+"/graphics.cfg","VIDEO2 1 0 1 1 1024 64")
legacy = Tidelight:GraphicsSettings.new(path)
raise "second profile" if legacy.error != "" || !legacy.indirect || legacy.local != 64 || legacy.reflections
["VIDEO3 1 1 1 1 512 64","VIDEO3 1 1 1 0 512 64 2","VIDEO2 1 1 1 1 512","VIDEO2 0 1 0 0 512 63","VIDEO1 0 1 1 0 513","VIDEO1 0 2 1 0 512","VIDEO1 0 1 1 0 512 trailing","x"*129].each ->(bad)
  File.write(path+"/graphics.cfg",bad)
  fallback = Tidelight:GraphicsSettings.new(path)
  raise "bad profile" if fallback.error == "" || !fallback.enhanced || !fallback.bloom || fallback.shadow != 2048
  fallback.save
  raise "recovery" if Tidelight:GraphicsSettings.new(path).error != ""
<< "PASS quality presets, independent toggles, shadow resolution, saves and damaged profiles"

raise "Legacy reflection size" if legacy.mirror_divisor != 2
g = Tidelight:GraphicsSettings.new(path)
g.change(10,2)
[4,1,2].each ->(divisor)
  g.change(13,-1)
  g.save
  stored = Tidelight:GraphicsSettings.new(path)
  raise "Mirror preference" if stored.mirror_divisor != divisor || stored.percent != -1 || stored.error != ""
File.write(path+"/graphics.cfg","VIDEO10 1 1 1 1 1024 64 1 3 1 1 -1 1 0 3")
bad = Tidelight:GraphicsSettings.new(path)
raise "Bad mirror" if bad.error == "" || bad.mirror_divisor != 2 || bad.percent != 100
<< "PASS reflection sizes, legacy default and Fast mode persistence"
