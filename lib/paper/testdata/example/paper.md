---
title: How Much Do the Higher DEFLATE Levels Buy?
short-title: Higher DEFLATE levels
subtitle: Compression ratio and throughput of zlib's nine levels on the files of one software project
authors:
  - name: Ada Brennan
    affiliation: Independent researcher, Leipzig, Germany
    orcid: 0000-0002-1825-0097
    email: ada.brennan@example.org
    corresponding: true
  - name: Tomás Ferreira
    affiliation: Department of Computer Science, University of Porto, Portugal
date: 13 December 2026
version: "1.0"
keywords: [lossless compression, DEFLATE, zlib, compression level, build tools]
abstract: >
  Build tools, web servers and package managers compress the files they ship with DEFLATE, and
  many of them expose its compression level as a setting. Raising it is cheap to configure, but
  the price in time and the return in bytes are rarely measured on the files a project actually
  ships. We compressed five files of five kinds from one open-source repository (prose, Markdown,
  program source, a JSON document and a TrueType font, 674 KB in all) with zlib 1.2.12 at each of
  the nine levels, recorded every output size, and timed fifteen runs per level over the whole
  corpus. The compression ratio rose by 7 to 22% from level 1 to level 6 and by at most 1.75%
  from level 6 to level 9; for three of the five files the gain beyond 6 was under a quarter of a
  percent. Throughput fell from 23.0 MB/s at level 6 to 11.1 MB/s at level 9, a per-run slowdown
  of 2.22 times, 95% CI [1.87, 2.56]. For files like these, level 6 keeps nearly all of what
  DEFLATE can save at less than half the cost of level 9. Projects that need smaller output gain
  more from a different format than from a higher level.
---

# Introduction {#sec:intro}

DEFLATE is the compressed data format behind gzip, zlib, ZIP archives and PNG images
[@deutsch1996deflate]. It joins two older ideas: a sliding-window search for repeated strings, after
@ziv1977universal, and prefix codes built from symbol frequencies, after @huffman1952method. The
format fixes how a stream is decoded but leaves the encoder free to decide how hard it searches for
matches. The zlib library turns that freedom into nine numbered levels, and most tools that compress
with it pass the choice on to their users.

The choice is usually made once and never revisited. A build script sets level 9 because the
largest number sounds like the best result; a web server keeps its default; a packaging tool picks
whatever its authors measured years ago on other files. Each of these is a trade between time and
bytes, and its terms depend on what is being compressed. A file whose symbols are already close to
uniform, in the sense of @shannon1948mathematical, leaves little for any level to find.

This paper measures that trade on the files of one software project. We ask two questions: how
much smaller does the output get as the level rises, and how much slower does compression become?
@sec:methods describes the files and the measurements, @sec:results reports them, and
@sec:discussion discusses what they mean for the tools that set the level.

# Methods {#sec:methods}

## Files

The corpus held five files from the repository of an open-source static site compiler, chosen to
cover the kinds of text and binary data such a project ships: an English essay in plain text, the
project's design notes in Markdown, one OCaml source file, a JavaScript Object Notation (JSON)
document describing a spreadsheet, and a TrueType font. @tbl:files lists them with their sizes. The
five files total 674 KB.

For each file we computed the order-0 entropy of its bytes,

$$
H = -\sum_{i=0}^{255} p_i \log_2 p_i ,
$$ {#eq:entropy}

where $p_i$ is the share of bytes with value $i$. @eq:entropy bounds what a code that treats each byte
independently could achieve, and serves here only to describe how varied each file is.

## Compression

Every file was compressed with zlib 1.2.12 through the standard library of Python 3.14, as a raw
DEFLATE stream with a 32 KB window and default memory settings, at each level from 1 to 9. We report
the compression ratio

$$
R = \frac{S_{\text{in}}}{S_{\text{out}}} ,
$$ {#eq:ratio}

where $S_{\text{in}}$ and $S_{\text{out}}$ are the sizes in bytes before and after compression, so
that a larger ratio means a smaller output. The gain from one level to another is the relative
change

$$
\Delta_{a \to b} = \frac{R_b - R_a}{R_a} .
$$ {#eq:gain}

Sizes are deterministic for a given zlib version and level, so each was measured once.

## Throughput

Timing used the five files joined into one buffer. After one warm-up pass at every level, we ran
fifteen rounds; each round compressed the buffer once at each level in order, and we recorded the
wall time of each call.[^timer] Throughput is the input size divided by that time. All runs were
made on one laptop with an Apple M5 processor running macOS 26.5, on mains power, with other work
running as on any developer's machine; we report every run instead of a summary bar so that this
spread stays visible [@weissgerber2015beyond].

# Results {#sec:results}

## Compression ratio

@tbl:files shows each file's entropy and its ratio by @eq:ratio at three levels, and @fig:ratio shows all nine.
Every file gained most between levels 1 and 4. The JSON document compressed best, from a ratio of
4.43 at level 1 to 5.32 at level 6, and the font worst, from 1.91 to 2.04. By @eq:gain, the gain from
level 1 to level 6 ranged from 6.9% for the font to 22.3% for the OCaml source.

: Files of the corpus, their order-0 entropy *H* and their compression ratio *R* at levels 1, 6 and 9. {#tbl:files}

| File | Size (KB) | *H* (bits/byte) | Level 1 | Level 6 | Level 9 |
|------|----------:|----------------:|------:|------:|------:|
| Prose | 9.2 | 4.52 | 2.04 | 2.18 | 2.18 |
| Markdown | 317.0 | 4.76 | 2.23 | 2.60 | 2.61 |
| OCaml source | 193.9 | 4.51 | 2.97 | 3.64 | 3.67 |
| JSON | 21.6 | 4.45 | 4.43 | 5.32 | 5.41 |
| TrueType font | 132.2 | 6.30 | 1.91 | 2.04 | 2.05 |

Beyond level 6 the curves are nearly flat. The prose gained nothing at all from level 6 to 9, the
Markdown 0.15%, the font 0.24%, the OCaml source 0.96% and the JSON document 1.75%. Over the
whole corpus the ratio was 2.36 at level 1, 2.72 at level 6 and 2.73 at level 9.

```chart
type: line
data: data/ratio.csv
x: level
y: ratio
group: type
x-label: Compression level (zlib, 1 to 9)
y-label: Compression ratio (input/output)
size: 1 0.62
```
: Compression ratio of each file at the nine zlib levels. Higher is smaller output. {#fig:ratio}

## Throughput

Throughput fell with every level (@fig:speed). It averaged 79.1 MB/s at level 1, 23.0 MB/s at level
6 and 11.1 MB/s at level 9. The runs scattered widely at the fast levels, where a single call took
only a few milliseconds and other work on the machine weighed more. Paired by round, level 6 was
faster than level 9 in every one of the fifteen rounds, by 11.9 MB/s on average, 95% CI [10.3, 13.5],
*t*(14) = 15.85, *p* < .001; level 9 took 2.22 times as long, 95% CI [1.87, 2.56].

```chart
type: dot
data: data/throughput.csv
x: level
y: mbps
error-kind: ci95
x-label: Compression level
y-label: Throughput (MB/s)
size: 1 0.62
```
: Compression throughput over the 674 KB corpus at each level. Dots are the 15 runs per level; bars are 95% confidence intervals of the mean (n = 15). {#fig:speed}

# Discussion {#sec:discussion}

The higher levels let the encoder follow longer chains of earlier matches and try harder to find a
longer one. Once most repeated strings in a file are found, as they are by level 6 in all five files
here, the remaining searches mostly confirm what is already known. The extra time is spent; the
bytes are not saved. That the JSON document gained the most is consistent with its many short,
repeated keys, where a longer search more often finds a slightly better match.

For a build tool the consequence is plain. Level 9 doubles the time spent compressing in exchange
for under 2% of the output on the best case here and nearly nothing on the rest. Where files are
compressed once and served many times, as on a web server serving static files, even a 1% saving
may pay for itself; where they are compressed on every build or every request, it rarely will.
A project that needs markedly smaller output is better served by a format with a larger window
and a better entropy stage, such as Zstandard [@collet2021zstandard], than by a higher DEFLATE
level. Older dictionary schemes such as Lempel–Ziv–Welch (LZW) [@welch1984technique] trade the other
way, for speed and simplicity, and are no help here.

The measurements have clear limits. The corpus is five files from one project, chosen to span
common kinds rather than sampled; a different mix, such as many small files or logs with long
repeated lines, may shift where the curve flattens. Timings come from one machine with background
load, which widened the spread at the fast levels; the ordering of levels held in every round,
but absolute rates on other processors will differ. We tested one zlib version with default memory
settings and did not vary the window or the strategy flags.

# Conclusion {#sec:conclusion}

On the files of one software project, zlib's level 6 kept all but 1.75% at most of the saving that
level 9 achieved, at less than half its time. Tools that let users choose a level should default to
6, and projects should measure their own files before raising it.

# Data availability {-}

The two data files behind the figures, the compression ratios and the timed runs, and the script
that produced them are available from the corresponding author on request.

# Funding {-}

This work received no specific funding.

# Conflicts of interest {-}

The authors declare no conflicts of interest.

[^timer]: Wall time from Python's `time.perf_counter`, on one thread, with no other compression running in the process.
