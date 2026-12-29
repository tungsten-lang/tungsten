# Test how the outer AV stage supervisor handles Process.spawn and system().
a = argv()
if a[0] == "system"
  exit(system(a[1]) ? 0 : 1)
p = Process.spawn(a[1...a.size])
exit(p.wait)
