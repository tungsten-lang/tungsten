use ../lib/material_cook

GC.enable
args = argv()
raise "Usage: cook-material INPUT_FOLDER NEW_OUTPUT_FOLDER" if args.size != 2
bytes = Tureal:MaterialCook.new.build(args[0],args[1])
<< "Cooked [bytes] texture bytes into [args[1]]"
