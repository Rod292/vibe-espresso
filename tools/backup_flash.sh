#!/bin/zsh
# Backs up the flash memory of an ESP32 in 256 KB chunks, resumable, at 115200 baud
# (the USB-serial bridge of the reTerminal E1001 drops bytes on long or fast reads).
# Usage: tools/backup_flash.sh <port> <size in MB> <output file>
set -u
port=$1; mb=$2; out=$3
chunk=262144; count=$((mb * 4))
esptool=(python3 ~/.platformio/packages/tool-esptoolpy/esptool.py)
parts=${out}.parts; mkdir -p $parts
for ((i = 0; i < count; i++)); do
  f=$parts/$(printf %03d $i).bin
  [[ -f $f && $(stat -f %z $f) == $chunk ]] && continue
  for try in {1..8}; do
    $esptool --port $port --baud 115200 read_flash $((i * chunk)) $chunk $f.tmp >$parts/last.log 2>&1 \
      && mv $f.tmp $f && break
    sleep 2
  done
  [[ -f $f ]] || { echo "failed at chunk $i:"; tail -2 $parts/last.log; exit 1; }
  echo "chunk $((i + 1))/$count"
done
cat $parts/[0-9]*.bin > $out && rm -r $parts && ls -l $out && shasum -a 256 $out
