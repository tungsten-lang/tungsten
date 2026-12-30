# Same serve_http handler as bin/commands/forge.rb, listening locally only.
listener = Socket.listen("127.0.0.1", ARGV[0].to_i, 128)
respond = -> (req)
  Response.new(200, "Hello World\n")
listener.serve_http(respond, 4)
