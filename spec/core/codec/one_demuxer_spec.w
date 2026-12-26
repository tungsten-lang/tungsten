# A program can load one demuxer file: demux_new makes the kinds that file reads
# and answers nil for a container no loaded file reads.

use core/codec/container/demux_ogg

raise "ogg: got nil" if demux_new(:ogg) == nil
raise "wav: got nil" if demux_new(:wav) == nil
raise "mp4: its file is not loaded" if demux_new(:mp4) != nil
<< "ok"
