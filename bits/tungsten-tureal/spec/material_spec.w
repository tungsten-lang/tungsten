use ../lib/material

rock = Tureal:MaterialSet.new(["rocky_terrain_02_arm_1k.jpg","rocky_terrain_02_diff_1k.jpg","rocky_terrain_02_nor_gl_1k.jpg","preview.jpg","license.txt"])
raise "base" if rock.paths[0] != "rocky_terrain_02_diff_1k.jpg"
raise "normal" if rock.paths[2] != "rocky_terrain_02_nor_gl_1k.jpg"
raise "ARM" if rock.mask(rock.paths[1]) != 26 || rock.mode(rock.paths[1]) != 1
raise "decode once" if rock.sources.size != 3
pack = Tureal:MaterialSet.new(["Mud_1K-JPG_Color.JPG","Mud_1K-JPG_NormalDX.jpg","Mud_ORM.png","roughness.png","base.txt",".ao.png","Emission.jpeg"])
raise "DX" if pack.modes[2] != 2 || pack.mask("Mud_ORM.png") != 18
raise "override" if pack.mask("roughness.png") != 8 || pack.mask("Emission.jpeg") != 32
raise "color" if pack.paths[0] != "Mud_1K-JPG_Color.JPG"
mix = Tureal:MaterialSet.new(["Base Color.png","NormalDX.png","NormalGL.png","ambient_occlusion.png","Metallic-Roughness.png"])
raise "GL preference" if mix.paths[2] != "NormalGL.png" || mix.modes[2] != 0
raise "MR" if mix.mask("Metallic-Roughness.png") != 10 || mix.mask("ambient_occlusion.png") != 16
raise "base color" if mix.paths[0] != "Base Color.png"
extra = Tureal:MaterialSet.new(["Color.dds","metalness.ktx2","normal_gl.TGA","rough.WEBP","occlusion.BMP"])
raise "more formats" if extra.sources.size != 5
raise "DDS export inputs" if !rock.cookable?() || extra.cookable?() || Tureal:MaterialSet.new(["normal.ktx2"]).cookable?()
[["preview.png"],["wood_color.jpg","metal_albedo.png"],["A_ORM.png","B_ARM.png"]].each ->(files)
  failed = false
  begin
    Tureal:MaterialSet.new(files)
  rescue error
    failed = true
  raise "unexpected match" if !failed
<< "PASS material channels, naming conventions, ambiguity and precedence"
