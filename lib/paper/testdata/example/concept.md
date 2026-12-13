# Paper: How much do the higher DEFLATE levels buy?

## Thesis
For the files a software project ships, raising DEFLATE from its default level 6 to level 9 saves
under two percent of the output while halving throughput, so build tools should keep level 6 and
spend the time elsewhere.

## Kind
empirical

## Outline
| Section | Argument | Words |
| --- | --- | --- |
| Introduction | The level is a knob everyone sets and few measure; what the format allows | 650 |
| Methods | Five files of five types, levels 1 to 9, sizes and repeated timings on one machine | 700 |
| Results | Ratios level off after 6; throughput falls by half from 6 to 9 | 600 |
| Discussion | Why the gains stop where they do, what it means for build tools, limits of one machine | 800 |
| Conclusion | Keep level 6; measure before raising it | 120 |

## Evidence
- data/ratio.csv: compression ratio of five repository files at levels 1 to 9, zlib 1.2.12
- data/throughput.csv: 15 timed runs per level over the 674 KB corpus, Apple M5, Python 3.14
- Deutsch 1996 (RFCs 1950 to 1952) for the formats; Ziv and Lempel 1977, Huffman 1952 and Shannon 1948 for
  its parts; Ziv and Lempel 1978, Storer and Szymanski 1982, Welch 1984, Cleary and Witten 1984,
  Witten et al. 1987, Duda 2013, Salomon 2006, Alakuijala and Szabadka 2016 and Collet 2021 for the
  family of methods and the newer formats; Weissgerber et al. 2015 for showing
  the runs instead of bars

## Look
Text font: Lora
Accent: #1F4E79

## Changelog
- 2026-12-13: first draft from the measurements of the same day
