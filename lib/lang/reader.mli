(** The reader model's verdicts (rewrite/storytelling.md): a text's cohesion counts set against the
    range of human text of the same kind and language ({!Reader_bands}), flagged only where the
    probe showed a measure separates human from generated text, only in that direction, and only
    past the 5th or 95th percentile of human text. *)

type kind = Fiction | Prose

val kind_of_string : string -> kind option

type verdict = Low | Within | High

type measure = {
  name : string;  (** echo, speed, contrast, temporal, words_per_sentence, restating *)
  value : float;
  band : float * float * float;  (** Human 5th, 50th and 95th percentile. *)
  verdict : verdict;  (** [Within] unless past the band in the direction that matters. *)
}

val min_words : int
(** Below this a text is too short to read for pace and continuity (1,000 words). *)

val has_bands : kind -> string -> bool
(** Whether human ranges exist for this kind and language. *)

val read : lang:string -> kind:kind -> Cohesion.t -> measure list
(** The measures with a human range for this kind and language; none below {!min_words}. *)

val warned : measure list -> measure list
(** The measures to warn about: those outside the human range, but only when two or more are. One
    measure past the 90 % range happens in about a fifth of human chapters; two in about 5 %, and in
    every chapter of the generated novel the probe read (storytelling.md §7.1). *)
