(** Word meaning as vectors, one space for the 8 languages: fastText's aligned Wikipedia vectors (CC
    BY-SA 3.0, see [data/vectors/LICENSE.md]), the words of each wordfreq list, reduced to 64
    dimensions and quantized. The reader model reads how far meaning moves between sentences and
    passages from them. *)

val dim : int

val attribution : string
(** The credit CC BY-SA asks for, in one line. *)

val cosine : float array -> float array -> float
(** For unit vectors: from -1 (opposed) through 0 (unrelated) to 1 (the same). *)

(** {2 Allocation-free accumulation, for words already in {!Freq.normalise}'s form} *)

val index : lang:string -> string -> int option

val weight : lang:string -> string -> float
(** A word's rarity weight, a / (a + p), p its frequency (Arora et al. 2017): what a run of words'
    meaning weighs it by. *)

val add : lang:string -> float array -> int -> float -> unit
(** [add acc i w] adds word [i]'s vector times [w] to [acc] ({!dim} long). *)

val add2 : lang:string -> float array -> float -> float array -> float -> int -> unit
(** [add2 a wa b wb i]: {!add} into two sums at once, the word decoded once. *)

val unit : float array -> float array option
(** The sum scaled to length 1; [None] when it is zero. *)
