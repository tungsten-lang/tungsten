use ../../../bits/tungsten-forge/lib/forge
router = Forge.instance.router
router.get("/", -> (req) Response.text("Hello World\n"))
Forge.run("127.0.0.1", ARGV[0].to_i)
