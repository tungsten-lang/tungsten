# Temper • 120 bpm. One tick in this sketch is a sixteenth note.
# Compose hand-score events for Tungsten Arranger's orchestral performance engine.
Dir.chdir(__dir__)
# One row per voice. Instrument, clef, section size, pan and gain.
voices = File.readlines("parts.txt").to_h do |line|
  voice, *part = line.split
  [voice.to_i, part]
end
# pedal, cello, inner harmony, answer, descant
harmony = {
 "d"=>%w[D2 D3 A3 F4 A4], "b"=>%w[Bb1 Bb2 F3 D4 F4],
 "g"=>%w[G1 G2 D3 Bb3 D4], "a"=>%w[A1 A2 E3 C#4 E4],
 "f"=>%w[F1 F2 C3 A3 C4], "c"=>%w[C2 C3 G3 E4 G4],
 "e"=>%w[E2 E3 B3 G4 B4], "G"=>%w[G1 G2 D3 B3 D4],
 "D"=>%w[D2 D3 A3 F#4 A4], "B"=>%w[B1 B2 F#3 D4 F#4]
}
chart = %w[d d d b d c b a g a d f b a d d a d b g a d c b g a a
           d b f c g b a d c b a d b f a a a d b f c g d b a D G B a D D]
raise unless chart.length == 58
lines = []
used = {}
up = ->(p) { p.sub(/\d/) { |s| (s.to_i+1).to_s } }
def dur(n) = Rational(n,4).to_s.delete_suffix("/1")
def motif(turn)
  [
    %w[A4 D5 E5 F5 C5], %w[D5 A4 Bb4 D5 F5],
    %w[G5 E5 C5 A4 C5], %w[E5 D5 C#5 B4 A4],
    %w[F#4 A4 E5 D5 A4], %w[B4 D5 E5 A4 G4],
    %w[F#5 E5 D5 C#5 B4], %w[A4 C#5 E5 G5 E5]
  ][turn]
end
chart.each_with_index do |ch,idx|
  b=idx+1
  bass,low,fifth,third,top=harmony[ch]
  rows=[]
  add=lambda do |v,t,d,p|
    rows << [t,v,"#{dur(t)} #{dur(d)} #{v} #{p}"]
    used[v]=true
  end
  accent = [3,16,18,21,24,35,38,42,45,49,53,57].include?(b)
  rest = [1,2,11,12,13,14,15,17,27,28,29,30,31,32,33,34,58].include?(b)
  strength = rest ? "mp" : (accent || b.between?(45,57) ? "ff" : "mf")
  lines << "bar #{b} #{4*idx}"
  lines << "#@ bar dyn=#{strength}"
  if b==58
    add[22,2,5,"E5"]; add[22,6,8,"D5 A5"]
    next lines.concat(rows.sort.map(&:last))
  end
  add[28,0, b==27 ? 9 : 15,bass] unless (28..31).cover?(b)
  add[26,0,14,fifth] unless [15,16,27].include?(b)
  if rest
    add[27,0,12,low] unless b==27
    [0,5,8,14].zip([third,top,up[third],up[top]]).each { |t,p| add[23,t,3,p] unless [15,17,27].include?(b) }
    if b.between?(28,34) || b <= 2
      add[31,0,10,up[third]] if b>=28
      add[31,11,5,up[top]] if b>=28
      add[22,4,5,up[top]] if b>=28
      add[22,12,4,up[third]] if b>=28
    end
    add[14,0,15,"A2"] if [2,14,15,34].include?(b)
  else
    [0,3,6,8,11,14].zip([low,fifth,low,low,third,fifth]).each { |t,p| add[27,t,2,p] }
    if b < 27 || b >= 35
      pattern = [third,top,up[fifth],top,third,up[fifth],top,up[third]]
      pattern.each_with_index { |p,j| add[25,2*j,2,p] }
    end
    add[5,0,10,third]
    add[6,0,10,fifth]
    add[13,0,4,"D3"]
    add[13,11,2,"A2"] if b.even?
    if b >= 45 || b.between?(21,26) || b==3
      add[9,0,6,fifth]; add[10,0,6,low]; add[11,0,5,bass]
      add[15,8,4,"B1"] if b.odd?
    end
  end
  if accent
    add[15,0,6,"B1"]
    add[18,0,6,"C4"]
    add[17,0,8,"D3"] if [3,21,45,53,57].include?(b)
    add[20,0,8,up[fifth]] if [3,24,45,53,57].include?(b)
  end
  if [1,3,5,7,9,11,13,18,20,22,24,26,35,37,39,41,43,45,46,47,48,49,50,51,52,53,54,55,56].include?(b)
    turn = b>=53 ? b-49 : (b>=45 ? (b-45)%4 : (b/2)%4)
    tune = motif(turn)
    [[0,3],[3,3],[6,2],[8,6],[14,2]].each_with_index do |(t,d),j|
      next if b==26 && t>8
      add[rest ? 22 : 24,t,d,tune[j]]
      add[7,t,d,tune[j]] if b>=45
      add[1,t,d,up[tune[j]]] if b.between?(49,56)
    end
  elsif b==57
    add[24,0,15,"D5 A5"]; add[7,0,12,"D5"]; add[20,9,7,"D5"]
  elsif !rest
    add[24,0,11,up[third]]
    add[24,12,4,up[top]]
  end
  lines.concat(rows.sort.map(&:last))
end
# The last bar is followed by the release of the room.
File.write("temper.txt",lines.join("\n")+"\n")
File.write("bars.csv","bar,tick\n"+(1..59).map { |b| "#{b},#{(b-1)*384}\n" }.join)
File.write("notation.txt","key 1 -1 minor\nkey 53 2 major\ntime 1 4 4\n"+used.keys.sort.map{|i|"staff #{i} #{voices.fetch(i)[1]}\n"}.join)
parts=used.keys.sort.map do |v|
  inst, _, count, pan, gain = voices.fetch(v)
  "part=#{v}:#{inst}:#{count}:#{pan}:#{gain}"
end
File.write("cues.txt", "temper score=temper.txt bars=1-58 qpm=120 inst=orchestra style=orchestra dynscope=score rubato=0 rit=0 breath=0 agogic=0 key=Dm meter=4/4 seed=7412 lead=0 bassant=0 bassv=28+27 melody=24+7+31 dart=all tail=8 room=hall human=1 #{parts.join(' ')}\n")
