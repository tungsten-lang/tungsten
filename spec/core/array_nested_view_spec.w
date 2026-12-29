# A view is a window on its backing storage, including for nested slices.
a = u8[7]
i = 0
while i < 7
  a[i] = 10 + i
  i += 1
v = a.slice_view(-5, 4)
w = v.slice_view(1, 20)
raise "view range" if w.size() != 3 || w[0] != 13 || w[2] != 15
w[0] = 41
raise "nested write" if a[3] != 41 || v[1] != 41
a[5] = 55
raise "parent write" if w[2] != 55
copy = w.copy(0, 2)
copy[0] = 23
raise "copy aliases" if w[0] != 41
raise "end view" if w.slice_view(3, 10).size() != 0
raise "invalid view" if w.slice_view(-4, 0) != nil || w.slice_view(4, 0) != nil || w.slice_view(0, -1) != nil
v.push(7)
w[1] = 51
raise "detached view" if v[2] != 14 || a[4] != 51
names = ["north", "east", "south", "west"]
s = names.slice_view(1, 2)
s[0] = "up"
raise "boxed index" if names[1] != "up"
raise "boxed equality" if s != ["up", "south"] || ["up", "south"] != s
<< "PASS nested array views"
