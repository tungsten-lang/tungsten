const send = () => new Response("Hello World\n", {headers:{"Content-Length":"12"}});
if (typeof Deno !== "undefined") {
  Deno.serve({hostname:"127.0.0.1", port:+Deno.args[0]}, send);
} else if (typeof Bun !== "undefined") {
  Bun.serve({hostname:"127.0.0.1", port:+process.argv[2], fetch:send});
} else {
  require("node:http").createServer((req,res) => {
    res.writeHead(200, {"Content-Length":"12", "Content-Type":"text/plain"});
    res.end("Hello World\n");
  }).listen(+process.argv[2],"127.0.0.1");
}
