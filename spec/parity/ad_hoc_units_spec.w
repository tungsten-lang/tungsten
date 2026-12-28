# A number followed by a word no unit table knows is a quantity in a unit of
# that name, spaced or not. Compiled code used to print `5` for `5 widgets`
# and drop the word.
#
# Cross-engine parity spec (scripts/parity.sh).

count = 5 widgets
<< count
<< 5widgets
<< 5 widgets + 3 widgets
<< 2.5 widgets
<< 12 widgets * 2
<< [1 widget, 2 widget]
<< (5 widgets == 5 widgets)
<< (5 widgets > 3 widgets)

begin
  << 5 widgets + 1 gadgets
rescue e
  << "widgets and gadgets do not add"

# Spelled-out prefixes are the real units, not ad hoc ones.
<< (5 kilometers == 5 km)
<< (5 kilometers | m)
<< (2 milliseconds == 2 ms)
<< (3 megawatts | kW)
<< (1 gigabit | MB)
<< (2 kilotonnes | kg)

# Words that end the number instead: modifiers, operators, tuple elements.
x = 3
<< 7 if x == 3
<< "in" if x in (0 3)
<< (x == 3 && x > 1)
