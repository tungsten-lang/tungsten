# Like a block while, a trailing while tests before the first iteration.
-> fit_cell(columns)
  pixels = 128
  pixels = pixels / 2 while pixels*columns > 4096
  pixels

<< fit_cell(4)
<< fit_cell(32)
<< fit_cell(41)
<< fit_cell(128)
visits = []
visits.push(1) while false
visits.push(visits.size) while visits.size < 3
<< visits
