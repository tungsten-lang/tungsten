# Parallax / "Escape velocity" · C sharp minor · 144 bpm
# A triptych of 4/4 bars per shot. A delayed answer walks backwards
# through the plucked notes while alto and clarinet exchange the subject.
Dir.chdir(__dir__)
$score = []
def beat(i)
  Rational(i, 4).to_s.delete_suffix("/1")
end
def put(onset, length, voice, *notes)
  $events << [onset, voice, "#{beat(onset)} #{beat(length)} #{voice} #{notes.join(" ")}"]
end
def up(p, i=1)
  p.sub(/\d/) { |v| (v.to_i+i).to_s }
end
def phrase(v, line, shift=0)
  line.split.each do |token|
    at, pitch, len = token.split("/")
    put(at.to_i, len.to_i, v, up(pitch,shift))
  end
end
chords = {
  "i"=>%w[C#2 G#2 E3 B3 D#4], "a"=>%w[A1 E2 C#3 B3 E4],
  "e"=>%w[E2 B2 G#3 D#4 F#4], "b"=>%w[B1 F#2 D#3 A3 C#4],
  "f"=>%w[F#1 C#2 A2 E3 G#3], "d"=>%w[D2 A2 F#3 C#4 E4],
  "s"=>%w[G#1 D#2 C#3 F#3 G#3], "v"=>%w[G#1 D#2 C3 F#3 G#3],
  "g"=>%w[G#1 D#2 B2 F#3 C#4], "A"=>%w[A1 E2 C#3 G#3 B3],
  "o"=>%w[C#2 G#2 E3 G#3 C#4], "x"=>%w[C#2 G#2 D#3 F#3 C#4]
}
form = %w[iix aAi eba ifs Aeb ifg Abs dds ixx ooi aig fAb iea bAs xgv ieA fab Aes iax ooo]
# Offset/pitch/duration in sixteenths. The first leap is a ninth.
theme = [
 "0/C#4/5 6/D#5/3 10/B4/2 13/G#4/3", "1/E4/3 5/B4/6 12/C#5/4", "0/G#4/9 10/F#4/2 12/D#4/3",
 "0/E4/5 6/F#5/3 9/E5/2 12/B4/4", "0/D#5/2 3/C#5/3 6/B4/5 12/F#4/3", "0/E4/10 11/G#4/3",
 "0/A4/4 4/E5/5 10/B4/2 12/C#5/4", "0/G#4/3 4/G#5/2 6/F#5/5 12/E5/4", "0/D#5/8 9/C#5/3 12/G#4/3",
 "0/C#5/6 7/D#5/3 10/E5/2 12/G#5/4", "0/F#5/3 3/E5/3 7/C#5/2 10/B4/6", "0/E5/6 6/D#5/6 12/C#5/4"
]
arrangement = [nil,0,1,0,2,0,2,nil,nil,0,0,2,0,1,nil,1,2,3,3,nil]
dynamics = %w[p mf mp p mf mf f mp p f f mp f f p mf f ff ff mf]
raise unless form.size == 20 && form.all? { |x| x.size == 3 }
form.each_with_index do |group, scene|
  group.each_char.with_index do |h, j|
    $events = []
    bar = scene*3+j
    $score << "bar #{bar+1} #{4*bar}" << "#@ bar dyn=#{dynamics[scene]}"
    root, fifth, third, color, ninth = chords.fetch(h)
    # Dedicated quiet passages for the eclipse, the proof, the steam and the final decay.
    strong = [5,6,9,10,12,13,15,16,17,18].include?(scene)
    pad = [up(fifth), up(third), color, ninth].uniq
    put(0, 15, 1, *pad) unless [8,19].include?(scene)
    put(1, 13, 2, up(root)) unless [8,14,19].include?(scene)
    if strong
      [[0,5,root],[6,2,root],[9,3,up(fifth,-1)],[13,2,root]].each { |t,d,p| put(t,d,3,p) }
      figure = [up(root),up(third),up(fifth),color,ninth,up(fifth),up(third),color]
      figure.rotate(j*3).each_with_index { |p,k| put(k*2, 2, 4, up(p)) }
      [1,7,11,15].each_with_index { |at,k| put(at,1,5,up(figure.reverse[k+j],2)) }
      [0,6,12].each { |at| put(at,3,6, up(root),up(fifth)) }
      put(0,4,7, up(root)) if j==0 || scene>15
      put(10,3,7,up(fifth)) if j==2
    elsif ![8,19].include?(scene)
      put(0, j==2 ? 8 : 14, 3, root) unless scene == 3
      [0,5,12].zip([ninth,color,up(fifth)]).each { |t,p| put(t,3,5, up(p)) }
      put(7,6,4,up(third)) unless scene == 7
    end
    if arrangement[scene]
      line = theme[3*arrangement[scene]+j]
      phrase(scene.even? ? 8 : 9,line)
      phrase(10,line, -1) if strong || scene == 1
      phrase(11,line) if scene>=16
    end
    if scene==0
      put(0,j==0 ? 12 : 8,8,%w[G#4 D#5 C#5][j])
      put(10,4,4,"G#5") if j==1
    elsif scene==7
      put(0,14,6,"D3","A3")
      [0,4,8,11,13,14,15].each { |at| put(at,1,7,"G#2") } if j==2
    elsif scene==8
      put(0,12,3,"C#1") if j==0
      put(5,7,5,%w[C#6 G#5 D#6][j])
      put(0,15,1,"C#3","G#4") if j==2
    elsif scene==14
      put(4,10,9,%w[F#4 B4 C5][j])
    elsif scene==19 && j==0
      put(0,14,1,"C#3","G#3","E4","C#5")
      put(0,12,3,"C#2")
      put(0,11,10,"C#4")
      put(0,5,7,"C#3")
      put(0,10,9,"C#5")
      put(6,5,5,"G#5")
      put(11,5,4,"C#6")
    end
    $score.concat($events.sort.map(&:last))
  end
end
File.write("escape.txt", $score.join("\n")+"\n")
File.write("cues.txt", <<~SCORE.lines.map(&:strip).join(" ")+"\n")
  escape score=escape.txt bars=1-60 qpm=144 room=hall tail=1 seed=30070 human=1
  inst=orchestra style=aswritten lead=0 rit=0 rubato=0 agogic=0 breath=0 key=C#m meter=4/4
  part=1:syn.pad:1:0.08:0.50 part=2:cello:2:-0.29:0.86 part=3:syn.sub:1:0:0.77
  part=4:syn.pluck:1:-0.54:0.54 part=5:syn.pluck:1:0.62:0.37 part=6:syn.saw:1:-0.07:0.23
  part=7:timpani:1:0.22:0.95 part=8:clarinet:1:-0.21:0.86 part=9:violin:2:0.23:0.94
  part=10:horn:1:0.06:0.99 part=11:flute:1:-0.48:0.66
SCORE
