# `Name(...)` builds an instance inside a class's own methods too, as it does
# everywhere else. Compiled, it was a call to a method `Name` of the object:
# "undefined method 'Money' for Money".
#
# Cross-engine parity spec (scripts/parity.sh).

+ Money
  -> new(@amount) ro
  -> +/1
    Money(@amount + @1.amount)
  -> doubled
    Money(amount * 2)
  -> with_tag(text)
    Tag(text, self)
  -> .zero
    Money(0)

+ Tag
  -> new(@text, @owner) ro

# A method called like a class is still the method.
+ Label
  -> new(@text) ro
  -> Tag(text)
    "method " + text
  -> made
    Tag("wins")

+ Shop:Item
  -> new(@name) ro
  -> copy
    Item(@name + "'")

<< "own class [(Money(3) + Money(4)).amount]"
<< "no operator [Money(5).doubled.amount]"
<< "class method [Money.zero.amount]"
tag = Money(6).with_tag("sale")
<< "another class [tag.text] [tag.owner.amount]"
<< "same-named method [Label.new("x").made]"
<< "in a namespace [Shop:Item.new("cup").copy.name]"
