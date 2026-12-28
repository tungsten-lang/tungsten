#!/usr/bin/env python3
"""Load a bounded deterministic corpus of malformed TWMS segments.

The parser is Tungsten (core/runtime/bridges_quartz_media.w), so it is driven
through a compiled program. Guard Malloc puts every heap buffer against an
unmapped page: reading or writing past one stops the program. A deliberate
overread checks first that it does.
"""
import os
import pathlib
import random
import struct
import subprocess
import sys
import tempfile
ROOT=pathlib.Path(__file__).resolve().parents[1]
GUARD_MALLOC='/usr/lib/libgmalloc.dylib'
LOAD_ALL="""
accepted = 0
rejected = 0
argv().each -> (path)
  begin
    VideoSegment.load(path).release
    accepted += 1
  rescue e
    rejected += 1
raise "segments leaked" if VideoEncoder.stats[:segments] != 0
<< "[accepted] accepted, [rejected] rejected"
"""
OVERREAD="""
fn overread(size) (i64) i64
  p = raw_malloc(size)
  raw_load_u8(p, size) ## i64
<< overread(4096)
"""
def build(directory,name,source):
    path=directory/f'{name}.w'; path.write_text(source.lstrip()); binary=directory/name
    subprocess.run([ROOT/'bin/tungsten','-o',binary,path],check=True,stdout=subprocess.DEVNULL)
    return binary
if sys.platform!='darwin':
    print('SKIP native TWMS sanitizers: requires macOS frameworks'); raise SystemExit(0)
with tempfile.TemporaryDirectory(prefix='av-sanitizers-') as d:
    directory=pathlib.Path(d); guarded=dict(os.environ,DYLD_INSERT_LIBRARIES=GUARD_MALLOC)
    control=subprocess.run([build(directory,'overread',OVERREAD)],env=guarded,capture_output=True,timeout=60)
    if control.returncode>=0: raise SystemExit('Guard Malloc did not stop a read past a heap buffer')
    binary=build(directory,'load-all',LOAD_ALL)
    header=bytearray(64); header[:4]=b'TWMS'; struct.pack_into('<IIIIIIIII',header,4,1,64,int.from_bytes(b'apcn','big'),160,90,24,1,1,0); struct.pack_into('<Q',header,40,0)
    corpus=[b'',b'TWMS',bytes(header),bytes(header)+b'\0'*24]
    # Every header count/length/geometry field, overflowed offsets, truncations,
    # invalid property lists and deterministic random byte mutations.
    for offset in range(4,56,4):
        for value in (0,1,63,64,0x7fffffff,0xffffffff):
            item=bytearray(header+b'\0'*24); struct.pack_into('<I',item,offset,value); corpus.append(bytes(item))
    # Structurally complete record with an offset+size overflow must be rejected.
    for offset,size in ((2**64-1,2),(0,0xffffffff),(1,1)):
        item=bytearray(header);struct.pack_into('<Q',item,40,4)
        record=bytearray(24); struct.pack_into('<QI',record,0,offset,size);record[20]=1;corpus.append(bytes(item+record)+b'junk')
    for metadata in (b'bad plist',b'bplist00',b'<?xml version="1.0"?><plist><array/></plist>',b'\xff'*256):
        item=bytearray(header); struct.pack_into('<I',item,36,len(metadata));struct.pack_into('<Q',item,40,4)
        record=bytearray(24);struct.pack_into('<QI',record,0,0,4);record[20]=1
        corpus.append(bytes(item)+metadata+bytes(record)+b'junk')
    randomizer=random.Random(20261101)
    for i in range(512):
        item=bytearray(header+b'\0'*randomizer.randrange(0,128))
        for _ in range(randomizer.randrange(1,12)): item[randomizer.randrange(len(item))]=randomizer.randrange(256)
        corpus.append(bytes(item[:randomizer.randrange(len(item)+1)]))
    files=[]
    for i,data in enumerate(corpus):
        file=directory/f'{i}.twms'; file.write_bytes(data); files.append(str(file))
    run=subprocess.run([binary,*files],env=guarded,capture_output=True,text=True,timeout=300)
    if run.returncode!=0: raise SystemExit(f'FAIL malformed TWMS corpus: exit {run.returncode}\n{run.stdout}{run.stderr}')
    print(f'PASS {len(corpus)} malformed TWMS cases under Guard Malloc: {run.stdout.strip()}')
