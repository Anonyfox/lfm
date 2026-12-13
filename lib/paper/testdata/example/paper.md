---
title: How Much Do the Higher DEFLATE Levels Buy?
short-title: Higher DEFLATE levels
subtitle: Compression ratio and throughput of zlib's nine levels on the files of one software project
authors:
  - name: Riverside Systems Lab
    organization: true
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

The level is not hidden inside the library either. The zlib wrapper stores a two-bit hint of the
level used, from fastest to maximum, in its header [@deutsch1996zlib], and a gzip member records in
its extra flags whether the slowest or the fastest algorithm wrote it [@deutsch1996gzip]. Neither
field changes how the data are decoded. They exist because the people who designed the formats
expected the trade to matter to whoever reads the file later, for instance a tool deciding whether
recompressing is worth the effort.

DEFLATE is one point in a family of methods that has grown for fifty years. The dictionary schemes
that followed the first Lempel–Ziv paper replaced the sliding window with a growing table of
phrases [@ziv1978compression; @welch1984technique], and @storer1982data showed how to mix literal
symbols with references to earlier text, the arrangement DEFLATE still uses. On the statistical side,
arithmetic coding removed the cost of rounding each symbol to a whole number of bits
[@witten1987arithmetic], and prediction by partial matching (PPM) used the preceding characters to
estimate the next one far more sharply than a static table can [@cleary1984data]. Asymmetric numeral
systems (ANS) later reached the compression of arithmetic coding at close to the speed of a Huffman
decoder [@duda2013asymmetric]. Textbook surveys list dozens of further variants
[@salomon2006data]. Against this background a DEFLATE level looks like a small knob, but it is the
one most deployed software actually exposes.

Newer formats move the same trade elsewhere. Brotli adds a built-in dictionary of common strings
and context modelling, with a window of up to 16 MB [@alakuijala2016brotli], and Zstandard pairs a
long-range match finder with an entropy stage built on ANS [@collet2021zstandard]. Both offer far
more levels than zlib. Before reaching for them, though, it is worth knowing what the old format
gives at each of its own settings, since it remains the default in most archive tools, servers and
language runtimes.

The question has practical weight because compression sits on the path of almost every file a
project publishes. Source archives, documentation sites, fonts and data files are compressed when
they are packaged, again when a server sends them, and sometimes a third time when a cache stores
them. A setting that costs twice the time at each of those steps, for a saving no reader notices,
is a cost paid quietly and often. Conversely, a setting that leaves easy savings on the table makes
every download a little larger for every user. Neither mistake shows up in a single build; both add
up across thousands of them.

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

The files were picked for their kind, not drawn at random. Prose and Markdown stand for the
documentation a project ships, the OCaml file for source code, the JSON document for configuration
and data, and the font for a binary asset whose tables hold little repetition. We left out formats
that are compressed already, such as PNG images and ZIP archives, because DEFLATE applied a second
time finds almost nothing in them and their ratios would only add noise to the comparison. All five
files were read as they are stored in the repository, with their line endings and trailing white
space intact.

The essay is a public-domain text of 9 KB that the project uses to test its prose checks. The
Markdown notes are the project's design document, 317 KB of headings, lists, tables and code
examples written over several weeks. The OCaml file is the parser of the project's Markdown dialect,
194 KB with long comments. The JSON document describes the sheets, columns and formulas of a budget
spreadsheet, and the font is the regular face of a serif family distributed under an open licence.
Their sizes span more than two orders of magnitude on purpose, because small files give a
compressor less history to draw on and many files that tools compress are small.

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

Sizes are deterministic for a given zlib version and level, so each was measured once. We used raw
streams because the two-byte zlib header and four-byte checksum, or the larger gzip header, would
add the same few bytes at every level and only blur the comparison for the smallest file. The window
size and memory level were left at their defaults since build tools almost never change them, and
the default strategy was used throughout.

## Throughput

Timing used the five files joined into one buffer. After one warm-up pass at every level, we ran
fifteen rounds; each round compressed the buffer once at each level in order, and we recorded the
wall time of each call.[^timer] Throughput is the input size divided by that time. All runs were
made on one laptop with an Apple M5 processor running macOS 26.5, on mains power, with other work
running as on any developer's machine; we report every run instead of a summary bar so that this
spread stays visible [@weissgerber2015beyond].

Each level was compared with level 6, zlib's default, using the fifteen paired rounds: within a
round the calls ran back to back, so slow phases of the machine affected every level of that round
alike. For the difference in throughput between two levels we report its mean with a 95% confidence
interval from Student's *t* distribution, and a paired *t* test. For the slowdown we report the mean
of the per-round ratios of time taken, again with its 95% interval. No run was discarded.

The measurement script compressed the data in memory, so neither reading from disk nor writing the
output entered the timings. It ran as the only foreground task, but the operating system, an editor
and a background build stayed active, which reflects the conditions under which build tools run on a
developer's machine rather than a quiet benchmark server. We consider the order of the levels and the
ratio between their times the robust results; the absolute rates depend on the processor and are
given only to make the scale concrete.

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

The order of the files did not change with the level. Entropy predicted it only loosely: the font,
with the highest order-0 entropy, compressed least, but the Markdown notes, with the second highest,
still compressed better than the prose. What the order-0 measure cannot see is repetition across
longer strings, which in the notes comes from recurring headings, identifiers and table syntax. The
largest single step for four of the five files was from level 3 to level 4, where zlib changes from
its fast matching routine to its slower one that defers the choice of a match by one byte; the
Markdown notes gained about as much from level 1 to level 2 (0.09 in ratio) as from level 3 to
level 4 (0.09).

Looked at file by file, the levels where gains stop differ. The prose reached its final ratio of
2.183 at level 6 and did not move again. The JSON document still gained 0.09 from level 6 to level
8 and nothing after. The OCaml source kept gaining in small steps up to level 9, by 0.035 over the
last three levels in all, and the font by only 0.005. No file lost ratio at a higher level, which
is not guaranteed in general: a longer search can choose a match that makes the next one worse, and
DEFLATE's encoder does not look ahead far enough to rule that out.

Measured in bytes, the differences are small. Of the 674 KB corpus, level 1 left about 285 KB,
level 6 about 248 KB and level 9 about 247 KB. The step from the fastest to the default level
therefore saved about 38 KB, and the step from the default to the slowest saved about one more.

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

Between level 1 and level 6 throughput fell by more than two thirds, from 79.1 to 23.0 MB/s, while
the corpus ratio rose by 15%. The cost per saved byte therefore grows steeply along the scale: the
first five steps bought about 0.36 in ratio, the last three about 0.01. In wall time, compressing the
674 KB corpus took about 9 ms at level 1, 29 ms at level 6 and 61 ms at level 9 on this machine.

The spread between runs shrank as the levels rose, from a standard deviation of 19.4 MB/s at level
1 to 3.5 MB/s at level 9. In relative terms it stayed between about a fifth and a third of the mean at
every level, which is what one would expect if background load slowed some rounds by a similar share
regardless of what was being compressed. The pairing by round removes most of that shared variation
from the comparison of levels.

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

The shape of the curve follows from how the encoder works. A DEFLATE match can be at most 258 bytes
long and reach at most 32 KB back [@deutsch1996deflate], so once the encoder finds the longest match
within that window there is nothing more to gain, however long it searches. The higher levels raise
the limits on how many earlier positions are tried and how long a match must be before the search
stops early. On text that repeats in long runs the first candidate is often good enough; on data with
many short, similar strings more candidates help. None of the levels change the entropy stage, which
remains a Huffman code built per block [@huffman1952method], so the ceiling set by the order-0
statistics of the literals stays where it was.

For a build tool the consequence is plain. Level 9 doubles the time spent compressing in exchange
for under 2% of the output on the best case here and nearly nothing on the rest. Where files are
compressed once and served many times, as on a web server serving static files, even a 1% saving
may pay for itself; where they are compressed on every build or every request, it rarely will.
A project that needs markedly smaller output is better served by a format with a larger window
and a better entropy stage, such as Zstandard [@collet2021zstandard], than by a higher DEFLATE
level. Older dictionary schemes such as Lempel–Ziv–Welch (LZW) [@welch1984technique] trade the other
way, for speed and simplicity, and are no help here. Methods with stronger models, such as PPM, may
save considerably more on text [@cleary1984data], but they decode slowly and are rarely supported where
DEFLATE is.

Our numbers agree with the advice that has long come with zlib, whose default of 6 was chosen as a
compromise between speed and size; what they add is how lopsided the compromise is on current
hardware and on the mix of files a modern project ships. The prose file, being only 9 KB, shows a
second effect: a short input gives the higher levels little history to search, so they reach their
ceiling early. Many files on a website are that small, which strengthens the case for the default
there.

Where the compression happens decides which side of the trade weighs more. A web server that
compresses each response on the fly spends the time on every request, and at level 9 it would
roughly halve the rate at which one core can serve compressed text. A static site generator or a
release script compresses once and serves the result many times; there the extra time is paid once
and the bytes are saved on every transfer, so level 9 can be worth it even for a gain of 1%. Package
builds sit in between: they run often during development and rarely for a release, which suggests a
low level for everyday builds and a high one only for what is published. In each case the decision
is cheap to measure on the project's own files, as done here, and costly to get wrong at scale.

The results also bear on how tools present the setting. A scale from 1 to 9 suggests nine evenly
spaced steps, but on these files the first four steps did most of the work and the last three
almost none. A tool could offer three named choices instead, fast, default and smallest, mapped to
levels 1, 6 and 9, and say what each typically costs. Users who need more than the default would
then be pointed towards a different format rather than towards a level that buys almost nothing.

The measurements have clear limits. The corpus is five files from one project, chosen to span
common kinds rather than sampled; a different mix, such as many small files or logs with long
repeated lines, may shift where the curve flattens. Timings come from one machine with background
load, which widened the spread at the fast levels; the ordering of levels held in every round,
but absolute rates on other processors will differ. We tested one zlib version with default memory
settings and did not vary the window or the strategy flags. Other implementations of the same
format, such as those tuned for speed with vector instructions, place their levels differently, and
their curves may look different from these. Finally, we measured compression only; decompression
speed in DEFLATE barely depends on the level that wrote the stream, so it does not enter the trade.

# Conclusion {#sec:conclusion}

On the files of one software project, zlib's level 6 kept all but 1.75% at most of the saving that
level 9 achieved, at less than half its time. Tools that let users choose a level should default to
6, and projects should measure their own files before raising it. Where every byte counts, a newer
format with a larger window and a stronger entropy stage is the better lever, and where time counts,
the lowest levels give up surprisingly little.

These conclusions rest on five files and one machine. A project can repeat the measurement on its
own files in a few minutes with the method described here, and should, before it changes a setting
that every later build will inherit.

# Data availability {-}

The two data files behind the figures, the compression ratios and the timed runs, and the script
that produced them are available from the authors on request.

# Funding {-}

This work received no specific funding.

# Conflicts of interest {-}

The authors declare no conflicts of interest.

[^timer]: Wall time from Python's `time.perf_counter`, on one thread, with no other compression running in the process.
