#!/bin/bash
# Streams the first 200,000 lines of each fastText aligned vector file (sorted by frequency).
cd "$(dirname "$0")"
for l in en de fr es it pt nl pl; do
  [ -s raw-$l.vec ] && continue
  curl -sSfL https://dl.fbaipublicfiles.com/fasttext/vectors-aligned/wiki.$l.align.vec 2>/dev/null | head -n 200001 > raw-$l.vec
  echo "$l $(wc -l < raw-$l.vec)"
done
