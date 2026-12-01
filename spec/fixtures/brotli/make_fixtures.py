#!/usr/bin/env python3
"""Golden inputs for spec/core/brotli_spec.w, made with the reference brotli CLI.

    python3 make_fixtures.py        (in this directory; needs `brotli` on PATH)

sample.txt is spec/fixtures/gzip/sample.txt (64000 bytes of text).  The hand-made
streams are written bit by bit (RFC 7932 section 9).  Every stream is stored as
Base64 text (NAME.br.b64, 76 columns) so that the fixtures travel in a patch.
"""
import base64, os, subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
SAMPLE = os.path.join(HERE, "..", "gzip", "sample.txt")


def brotli(args, data):
    return subprocess.run(["brotli", "-c"] + args, input=data, stdout=subprocess.PIPE, check=True).stdout


class Bits:
    def __init__(self):
        self.acc = 0
        self.n = 0
        self.out = bytearray()

    def put(self, value, count):
        self.acc |= value << self.n
        self.n += count
        while self.n >= 8:
            self.out.append(self.acc & 255)
            self.acc >>= 8
            self.n -= 8

    def align(self):
        if self.n:
            self.out.append(self.acc & 255)
            self.acc = 0
            self.n = 0

    def raw(self, data):
        self.align()
        self.out += data

    def done(self):
        self.align()
        return bytes(self.out)


def write(name, data):
    with open(os.path.join(HERE, name + ".b64"), "wb") as f:
        f.write(base64.encodebytes(data))


def main():
    sample = open(SAMPLE, "rb").read()
    write("sample.q1.br", brotli(["-q", "1"], sample))
    write("sample.q5.br", brotli(["-q", "5"], sample))
    write("sample.q11.br", brotli(["-q", "11"], sample))
    write("sample.w10.br", brotli(["-q", "5", "-w", "10"], sample))
    write("sample.large.br", brotli(["-q", "5", "--large_window=28"], sample))
    write("empty.br", brotli([], b""))
    # WBITS 16, a metadata block of 5 bytes, then an empty last block
    b = Bits()
    b.put(0, 1)
    b.put(0, 1); b.put(3, 2); b.put(0, 1); b.put(1, 2); b.put(4, 8)
    b.raw(b"META!")
    b.put(1, 1); b.put(1, 1)
    write("metadata.br", b.done())
    # WBITS 16, an uncompressed meta-block "hello", then an empty last block
    b = Bits()
    b.put(0, 1)
    b.put(0, 1); b.put(0, 2); b.put(4, 16); b.put(1, 1)
    b.raw(b"hello")
    b.put(1, 1); b.put(1, 1)
    write("stored.br", b.done())
    # the same, claiming 60000 bytes
    b = Bits()
    b.put(0, 1)
    b.put(0, 1); b.put(0, 2); b.put(59999, 16); b.put(1, 1)
    b.raw(b"hello")
    write("stored_short.br", b.done())


if __name__ == "__main__":
    main()
