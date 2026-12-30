require_relative "race"
# Includes startup, input, color conversion, encode and MP4 finalization.
# Same 6-frame cycle at 60 fps for all three paths.
src="work/pixels.rgba"
raise unless File.size(src) == 3840*2160*4*6
common = %w[ffmpeg -nostdin -y -v error -stream_loop 19 -f rawvideo -pix_fmt rgba -s 3840x2160 -r 60 -i] + [src]
vt = %w[-frames:v 120 -c:v hevc_videotoolbox -profile:v main10 -b:v 100000000 -g 48 -bf 2 -tag:v hvc1 -colorspace bt709 -color_trc bt709 -color_primaries bt709]
jobs = {"Tungsten"=>["work/encode"]}.transform_values { |v| v+[src,"3840","2160","120","100000000"] }
{"FFmpeg"=>"","FFmpeg-fast"=>":flags=fast_bilinear"}.each do |name,flags|
  jobs[name]=common+["-vf","scale=out_color_matrix=bt709:out_range=tv#{flags},format=p010le"]+vt
end
res = jobs.transform_values { |c| {cmd:c,ms:[]} }
6.times do |i|
  names = jobs.keys.rotate(i/2)
  names.reverse! if i.odd?
  names.each do |key|
    path = File.expand_path("work/#{key}.mp4")
    ms=measure(jobs[key]+[path])
    puts "#{key} #{ms}"
    res[key][:ms] << ms if i>0
    if i==5
      s=JSON.parse(`ffprobe -v error -count_frames -show_entries stream=nb_read_frames,width,height,pix_fmt,color_space,codec_name -of json #{path}`)["streams"].first
      raise s.inspect unless s.values_at("codec_name","width","height","pix_fmt","nb_read_frames")==["hevc",3840,2160,"yuv420p10le","120"]
      res[key].merge!(stream:s,bytes:File.size(path),fps:(120000.0/res[key][:ms].sort[2]).round(2))
      puts res[key]
    end
    File.delete(path) if i<5 || key=="FFmpeg-fast"
  end
end
File.write("capture/video.json", JSON.pretty_generate(res)+"\n")
