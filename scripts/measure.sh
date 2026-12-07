#!/bin/zsh
# Measures CPU (ps %cpu, one core = 100%) and per-frame times from the app's log for each background-removal
# quality and size. The overlay must already be showing (camera on). Usage: scripts/measure.sh > docs/perf-raw.txt
set -u
LOG=~/Library/Logs/JLPTeacherOverlay/overlay.log
pid=$(pgrep -x JLPTeacherOverlay) || { echo "app not running"; exit 1; }
sample() {  # label
  sleep 4
  local cpus=() i
  for i in 1 2 3 4 5; do cpus+=$(ps -o %cpu= -p $pid | tr -d ' '); sleep 2; done
  local rss=$(ps -o rss= -p $pid | tr -d ' ')
  local stats=$(grep stats $LOG | tail -4 | sed -E 's/.*stats //' | tr '\n' '|')
  echo "$1 | cpu% ${cpus[*]} | rss ${rss}KB | ${stats}"
}
for shape in person circle; do
  open "jlp-teacher-overlay://shape?value=$shape"
  for q in fast balanced accurate; do
    for w in 280 640; do
      open "jlp-teacher-overlay://quality?value=$q"; open "jlp-teacher-overlay://size?value=$w"
      sample "shape=$shape quality=$q width=$w"
    done
  done
done
open "jlp-teacher-overlay://quality?value=balanced"; open "jlp-teacher-overlay://size?value=280"; open "jlp-teacher-overlay://shape?value=person"
