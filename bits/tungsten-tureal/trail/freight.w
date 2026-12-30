in Platte

# A sale is contracted at departure. Demand changes during the trip
# affect future loads, never the outstanding invoice.
+ FreightLine
  ro :name, :partner, :cell, :cargo, :lot, :goods, :reward, :quantity, :path
  ro :duration, :due, :invoice, :quote, :trips, :revenue
  rw :crew, :protect

  -> new(@name,@partner,@cell,@cargo,@lot,@goods,@reward,@quantity,ceiling)
    @ceiling = ceiling
    @quote = ceiling
    @path = []
    @crew = false
    @protect = false
    @duration = 0
    @due = 0
    @invoice = 0
    @trips = 0
    @revenue = 0

  -> connect(route)
    @path = route
    @duration = [1,(@path.size+1) / 3].max

  -> reserve
    @protect ? @lot : 0

  -> ready?(stock)
    @crew && @due == 0 && stock >= @lot+reserve()

  -> compete
    @quote = [3,@quote-4].max

  -> advance(week,offer,premium)
    @quote += 1 if @quote < @ceiling
    if @due == week
      @revenue += @invoice
      @trips += 1
      @due = 0
      @invoice = 0
    elsif offer != nil
      @invoice = offer+premium
      @due = week+@duration
      compete()

  -> status(week)
    return "Scout to [@partner] and resolve the encounter." if @path.empty?
    return "Due week [@due]   /   $[@invoice] locked   /   [@trips] trips" if @due >= week
    (@crew ? "Staffed" : "Idle")+"   /   [@duration] wk transit   /   $[@revenue] earned"
