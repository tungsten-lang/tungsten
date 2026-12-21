use ../lib/page_cook
use ../lib/pages

-> sample_at(data,index)
  data.byte_at(index)+256*data.byte_at(index+1)

path = File.join(Env.get("TMPDIR") || "/tmp","tureal-"+Random.uuid.to_s+".tvg")
begin
  heights = u8[65*65*2]
  65.times ->(z)
    65.times ->(x)
      heights[(z*65+x)*2] = x+2*z
      heights[(z*65+x)*2+1] = 0
  cook = Tureal:PageCook.new(1,heights)
  cook.write(path)
  flat = File.open(path,"rb") ->(file) file.read()
  raise "Directory" if flat.size != 8+2456*5 || flat.slice(0,8) != "TVG11000"
  raise "Planar bounds" if sample_at(flat,8) != 0 || sample_at(flat,10) != 192 || sample_at(flat,12) != 0
  # A single sharp peak between the coarse samples must survive in
  # the fine mesh and raise the parent's error and height bounds.
  cook.store(heights,2*(9*65+7),1025)
  cook.write(path)
  peak = File.open(path,"rb") ->(file) file.read()
  raise "Displacement" if sample_at(peak,10) != 1025 || sample_at(peak,12) != 1000
  base = 8+5*6
  raise "Coarse page" if peak.slice(base,2450) != flat.slice(base,2450)
  nw = base+2450
  raise "Fine page" if sample_at(peak,nw+2*(10*35+8)) != 1025
  raise "Halo" if sample_at(peak,nw+2*(10*35+34)) != 51 || sample_at(peak,nw+2450+2*(10*35)) != 49
  pages = Tureal:TerrainPages.new(nil,nil,path,0,5,1,64,10,-1)
  raise "Initial reads" if pages.reads != 0 || pages.count != 5 || pages.source_triangles != 8192
  ["TVG1","TVG19000","TVG11000","BAD11000"].each ->(header)
    File.write(path,header)
    failed = false
    begin
      Tureal:TerrainPages.new(nil,nil,path,0,5,1,64,10,-1)
    rescue err
      failed = true
    raise "Accepted malformed page set" if !failed
  << "PASS terrain directory, displacement, page boundaries and truncated files"
ensure
  File.delete(path) if File.file?(path)
