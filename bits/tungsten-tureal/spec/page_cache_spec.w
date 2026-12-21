use ../lib/pages
use ../lib/lens

# The same tree can be refined in a different order. Losing just one
# branch must nevertheless invalidate the previously submitted cut.
status = u8[21]
order = i64[13]
saved = i64[3]
[0,1,2,3,4,9,10,11,12,5,6,7,8].each_with_index ->(id,i)
  order[i] = id
  status[id] = id < 3 ? 2 : 1
count = tu_save_branches(saved,status,order,13)
raise "Missing branches" if count != 3 || !tu_same_branches(saved,status,count)
status[2] = 1
status[3] = 2
raise "Different branches" if tu_same_branches(saved,status,count)
ids = i64[4]
ages = i64[4]
[1,13,2,14].each_with_index ->(id,i) ids[i] = id
tu_touch_pages(ids,ages,status,4,10)
raise "Age" if ages[0] != 10 || ages[1] != 0 || ages[2] != 10
raise "Tie order" if tu_free_page(ids,ages,status) != 1
ages[1] = 5
raise "Least recent" if tu_free_page(ids,ages,status) != 3
status[13] = 1
status[14] = 1
raise "Protected" if tu_free_page(ids,ages,status) != -1
<< "PASS terrain branch sets, protected slots and stable eviction order"
