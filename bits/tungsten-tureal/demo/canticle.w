use ../game/orchestra
use ../lib/output
in Meridian

# Twelve quarter-second subdivisions to a bar. The five shots are two
# bars each. The room tail can overlap the next bar or the next loop.
+ Canticle
  ro :mix

  -> new
    @bank = Tidelight:Orchestra.new
    @mix = Tureal:Mixer.new
    @mix.play(@bank.surf,"water",~0.32,-~0.3,~0.86,true)
    @mix.play(@bank.surf,"water",~0.24,~0.4,~1.07,true)
    @score = [
      [0,-5,0,3,7,14],[-4,-4,0,3,8,15],
      [-2,-2,2,5,10,17],[3,-5,3,7,10,15],
      [5,-7,0,5,8,12],[-2,-2,2,5,9,14],
      [-4,-4,0,3,7,15],[0,-5,0,3,7,19],
      [-5,-5,2,5,7,14],[0,-5,0,2,7,12]]
    @tune = [[7,10], [12,15], [14,12], [10,7], [8,12], [17,14], [15,10], [7,3], [2,7], [0,0]]
    @next = 0
    @tick = 0

  -> note(voice,key,amp,pan,delay,duration,send)
    p = Math.pow(~2.0,key / ~12.0)
    v = @mix.play(voice,"hall",amp,pan,p,false,delay,2)
    v.gate(duration,duration / 3)
    v.send = send

  -> step(delay)
    bar = (@tick / 12) % 10
    n = @tick % 12
    chord = @score[bar]
    if n == 0
      note(@bank.bass,chord[0],~0.44,0,delay,138000,~0.34)
      note(@bank.bow,chord[1]-12,~0.25,-~0.31,delay,204000,~0.79)
      note(@bank.bow,chord[2],~0.17,~0.42,delay+200,171000,~0.69)
      note(@bank.bow,chord[3],~0.12,-~0.62,delay+980,155000,~0.72)
      note(@bank.bell,chord[5]-12,~0.18,~0.27,delay,149000,~0.86) if bar%2 == 0
    if n == 0 || n == 6
      melody = @tune[bar][n / 6]
      note(@bank.pipe,melody-12,~0.129,~0.13,delay+2130,70700,~0.73) if bar > 1 && bar < 9
    pattern = [1,0,2,4,0,3,5,0,4,3,0,2]
    if pattern[n] > 0 && !(bar == 9 && n > 4)
      pan = (n%3-1)*~0.42
      note(@bank.harp,chord[pattern[n]],n%3 == 0 ? ~0.26 : ~0.137,pan,delay,99000,~0.62)
    @tick += 1

  -> render(count)
    while @next < @mix.clock+count
      step(@next-@mix.clock)
      @next += 12000
    @mix.render(count)

  -> live(muted)
    count = Tureal:Audio.needed
    @mix.gain("master",muted ? ~0.0 : ~0.86)
    Tureal:Audio.push(render(count)) if count > 0
