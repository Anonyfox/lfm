(** Word meaning as vectors, one space for the 8 languages: fastText's aligned Wikipedia vectors (CC
    BY-SA 3.0, see [data/vectors/LICENSE.md]), the words of each wordfreq list, reduced to 64
    dimensions and quantized. The reader model reads how far meaning moves between sentences and
    passages from them. *)

val languages : string list
val dim : int

val attribution : string
(** The credit CC BY-SA asks for, in one line. *)

val word : lang:string -> string -> float array option
(** A word's unit vector, looked up as {!Freq} normalises; [None] for words outside the list. *)

val mean : lang:string -> string list -> float array option
(** The meaning of a run of words: their vectors weighted by rarity (a / (a + p), p the word's
    frequency; Arora et al. 2017), summed and normalised; function words and pronouns left out.
    [None] when no word has a vector. *)

val cosine : float array -> float array -> float
(** For unit vectors: from -1 (opposed) through 0 (unrelated) to 1 (the same). *)
