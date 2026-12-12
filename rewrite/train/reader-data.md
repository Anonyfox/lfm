# The reader model's data: sources and how to rebuild it

Everything `lib/lang/data` and the generated modules hold can be rebuilt from these sources. Only the
data files and statistics ship; reference texts never do.

| What | Source | Licence | Rebuild |
| --- | --- | --- | --- |
| Word frequency (`data/freq`) | wordfreq 3.2.0 "small" lists, `wordfreq/data/small_<lang>.msgpack.gz` on GitHub | CC BY-SA 4.0 | Decode the msgpack (cB buckets) to text, headers as in the files |
| Word vectors (`data/vectors`) | fastText aligned vectors, `https://dl.fbaipublicfiles.com/fasttext/vectors-aligned/wiki.<lang>.align.vec`, first 200,000 lines | CC BY-SA 3.0 | `fetch_vectors.sh`, then `python3 -I pack_vectors.py <dir> lib/lang/data/vectors lib/lang/data/freq` |
| Rating weights (`norms_weights.ml`) | Glasgow Norms, OSF 42s65 (`GlasgowNorms.xlsx`); Lancaster Sensorimotor Norms, OSF rwhs6 (`Lancaster_sensorimotor_norms_for_39707_words.csv`) | CC BY 4.0 both | `python3 -I fit_norms.py <dir with both files> . lib/lang/norms_weights.ml` |
| Human ranges (`reader_bands.ml`) | The copy.machine corpus (human web text, 8 languages), plus public-domain novels from Project Gutenberg, cut into ~3,000-word samples after their first 20 paragraphs | Public domain (novels) | `dune exec rewrite/train/probe.exe -- --bands lib/lang/reader_bands.ml fiction-human:de:<dir> fiction-human:en:<dir>` |

The Gutenberg novels:
- German: 34811, 5323, 46184, 53628, 18148, 22367, 34717, 35328 (Mann, Fontane, Schnitzler, Kafka,
  Musil).
- English: 64317, 67138, 75201, 863, 1155, 61168, 543, 2005, 2233 (Fitzgerald, Hemingway, Christie,
  Lewis, Wodehouse).
