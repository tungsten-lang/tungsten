# In a method body the candidates include the methods on self.
#
# spec: compiled-rejects -- did you mean 'level'?
# spec: interpreter-rejects -- did you mean 'level'?

+ Tank
  ro :level

  -> new
    @level = 4

  -> show
    << levle

Tank.new.show
