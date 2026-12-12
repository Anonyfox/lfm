# Word vectors: fastText aligned vectors

The files in this folder are derived from the aligned word vectors of fastText
(https://fasttext.cc/docs/en/aligned-vectors.html), trained on Wikipedia and aligned into one space for
44 languages:

- A. Joulin, P. Bojanowski, T. Mikolov, H. Jégou, E. Grave. Loss in Translation: Learning Bilingual Word
  Mapping with a Retrieval Criterion. EMNLP 2018.
- P. Bojanowski, E. Grave, A. Joulin, T. Mikolov. Enriching Word Vectors with Subword Information.
  TACL 2017.

They are licensed under CC BY-SA 3.0 (https://creativecommons.org/licenses/by-sa/3.0/); the rest of lfm
stays MIT.

Changes by lfm: for each of en, de, fr, es, it, pt, nl, pl, only the words of the language's wordfreq
list (data/freq) that have a vector, at most 20,000, in frequency order; projected to 64 dimensions by
one principal component analysis fitted on a sample of all eight languages together (53% of the
variance kept), centred on the language's own mean, scaled to unit length and quantized to one byte per dimension.

Format: a header line `LFMV1 <dimensions> <words> <scale>`, the words one per line, an empty line, then
the bytes, one row per word: value = (byte - 128) / scale.
