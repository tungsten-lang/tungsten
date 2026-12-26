# In a method body the candidates include the methods on self.

+ Tank
  ro :level

  -> new
    @level = 4

  -> show
    << levle

Tank.new.show
