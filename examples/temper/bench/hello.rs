// Deliberately minimal GET-only loopback fixture. One thread per connection.
use std::{io::{BufRead, BufReader, Write}, net::{TcpListener, TcpStream}, thread};
fn serve(mut stream: TcpStream) -> std::io::Result<()> {
    stream.set_nodelay(true)?;
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut line = Vec::new();
    loop {
        line.clear();
        if reader.read_until(b'\n', &mut line)? == 0 {return Ok(());}
        if line == b"\r\n" {
            stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 12\r\n\r\nHello World\n")?;
        }
    }
}
fn main(){
    let port = std::env::args().nth(1).unwrap();
    for s in TcpListener::bind(format!("127.0.0.1:{port}")).unwrap().incoming().flatten() {
        thread::spawn(move || serve(s));
    }
}
