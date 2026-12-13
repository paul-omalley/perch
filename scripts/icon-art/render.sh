#!/bin/bash
cd ~/Developer/perch-icon-art && python3 make_art.py >/dev/null
V=~/Applications/VectorCraft.app/Contents/MacOS/vectorcraft-cli
for n in "$@"; do timeout 300 $V run --in svg/$n.svg --export $n.png --scale 1 2>&1 | grep -E '"error|warnings":\[".' | cut -c1-200; done
python3 comp.py
