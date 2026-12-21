use ../lib/texture_layout
use ../tests/texture_samples

-> invalid_texture(bytes)
  failed = false
  begin
    Tureal:TextureLayout.recognize(bytes)
  rescue error
    failed = true
  raise "Accepted bad texture" if !failed

raise "image sniff" if Tureal:TextureLayout.recognize([0,1,2,3]) != nil
dds = Tureal:TextureLayout.recognize(dds_sample())
ktx = Tureal:TextureLayout.recognize(ktx_sample())
raise "DDS" if dds.levels != [[8,8,128,32,32],[4,4,160,8,8],[2,2,168,8,8],[1,1,176,8,8]]
raise "KTX2" if ktx.levels != [[8,8,248,32,32],[4,4,240,8,8],[2,2,232,8,8],[1,1,224,8,8]]
raise "BC5" if Tureal:TextureLayout.size_for(5,13,6) != 128
raise "BC7" if Tureal:TextureLayout.size_for(7,1,1) != 16
raise "BC4" if Tureal:TextureLayout.size_for(4,1,11) != 24
<< "PASS block padding, mip ordering, compressed and ordinary image recognition"
[4,30,90,105,160,183].each ->(n) invalid_texture(dds_sample().slice(0,n))
[[12,0],[16,65535],[28,5],[76,4],[112,512],[84,0x30315844]].each ->(change)
  b = dds_sample()
  mip_word(b,change[0],change[1])
  invalid_texture(b)
[[4,0],[12,0],[12,144],[20,0],[24,16385],[28,2],[32,2],[36,6],[40,9],[44,1],[44,7],[48,165],[80,240],[84,1],[88,31],[96,36],[104,216],[128,12],[152,1000]].each ->(change)
  b = ktx_sample()
  mip_word(b,change[0],change[1])
  invalid_texture(b)
<< "PASS malformed headers, invalid faces, unsupported encodings, overlaps, overflow and truncated mips"
