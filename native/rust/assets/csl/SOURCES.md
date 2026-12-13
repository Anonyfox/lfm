# CSL styles and locales

The citation styles a paper is formatted in (paper.md 3 and 5; `src/bib.rs`), and the locale files
that give their terms in the paper's language. Built into the native archive, shipped unmodified.

Licence: Creative Commons Attribution-ShareAlike 3.0 Unported
(https://creativecommons.org/licenses/by-sa/3.0/), as each file's `<rights>` element states; the
locales repository asks software using its files to mention the CSL project and link to
https://citationstyles.org/. Credit line: `Lfm_native.Bib.attribution`. Downloaded 2026-12-13.

## Styles

From https://github.com/citation-style-language/styles at commit
`8bbaff7b12e9dd903c3f2c2ad66986972f05c930`, each from
`https://raw.githubusercontent.com/citation-style-language/styles/<commit>/<file>`:

| `lfm.json` style | File | Title |
| --- | --- | --- |
| `apa` | `styles/apa.csl` | APA Style 7th edition |
| `ieee` | `styles/ieee.csl` | IEEE Reference Guide version 11.29.2023 |
| `vancouver` | `styles/nlm-citation-sequence.csl` | NLM/Vancouver: Citing Medicine 2nd edition (citation-sequence); the repository's `vancouver` is renamed to it (`renamed-styles.json`) |
| `chicago` | `styles/chicago-author-date.csl` | Chicago Manual of Style 18th edition (author-date) |
| `nature` | `styles/nature.csl` | Nature |

`bib.rs` reads them as published, with one correction made in memory, not in the files: a `<names>`
with children but no `<name>` (the NLM style's author macro) gets an empty `<name/>`, since hayagriva
renders no names there while CSL applies the default name options.

## Locales

From https://github.com/citation-style-language/locales at commit
`1d8cae8dcf374f0afc637d4b2085ccba99efde97`, each from
`https://raw.githubusercontent.com/citation-style-language/locales/<commit>/<file>`: `locales-en-US.xml`
(CSL's fallback), `en-GB`, `de-DE`, `fr-FR`, `es-ES`, `it-IT`, `nl-NL`, `pt-PT`, `pt-BR`.

## Checksums

| File | sha256 |
| --- | --- |
| `styles/apa.csl` | `3917def5fc951b104d64216c3373096042368b9704ba269ca83c14ebaba889fc` |
| `styles/chicago-author-date.csl` | `002fade78d7e4fe9d42936a16b43a8066b097013f6255df40b1bfba6631eff9b` |
| `styles/ieee.csl` | `c8f17757889a834a38165e791994e9f0b79e228fc909c797876b6ca6f6138737` |
| `styles/nature.csl` | `15b1272a3c360168e0b51ab9257534b08ced67190ed57be7a1c32cea8fc87be8` |
| `styles/nlm-citation-sequence.csl` | `492f7935df42054b33d515f7275122f419780df990ea35925dcbbff0fecf1137` |
| `locales/locales-de-DE.xml` | `befaeb7c9b4f2ce8e4b7e4ef028500c317ba4e92a5edf2125dad267b9b9951ad` |
| `locales/locales-en-GB.xml` | `e4a1fed9cec04b5fed5e9027b4055925cd4d8f7c9fe233eb0ceca6d4be3999f6` |
| `locales/locales-en-US.xml` | `ac864c7c21166b4390d82c31792cdc509400727fa0060b43d8aa17e07f9cb079` |
| `locales/locales-es-ES.xml` | `86d0a08e4e3f7377dca7593649c5d149d4d300650530f5249c0a2f44ad993bc4` |
| `locales/locales-fr-FR.xml` | `bd6820660e6a4dab73bfd48df7348320708263b413c06fdd2e5445bcdf788bfb` |
| `locales/locales-it-IT.xml` | `71ac17266a44a9054f4203d75fcf7a14588c621d06280177902bbc922f124778` |
| `locales/locales-nl-NL.xml` | `6e5e7f23ed696903b05e36d766b4334b6a6863653d5a1176706df23492deb6d5` |
| `locales/locales-pt-BR.xml` | `f67d781260405ea7617d43e20eb0c363e4e3db4e420d9b017ba9c9c2b797e12b` |
| `locales/locales-pt-PT.xml` | `319c2d60bd46355155f549b646078c345e492309b2347db5ea309d2469b689b3` |
