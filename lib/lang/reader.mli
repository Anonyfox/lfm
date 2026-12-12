(** The reader model's verdicts (rewrite/storytelling.md): a text's cohesion counts set against the
    range of human text of the same kind and language ({!Reader_bands}). A measure is judged only
    where held-out validation showed it separates without false alarms (storytelling.md §7.2), only
    in the direction that harms reading, and only past the outer 2.5 % of human texts; the rest are
    shown with their range. *)

type kind = Fiction | Prose

val kind_of_string : string -> kind option

type verdict = Low | Within | High

type measure = {
  name : string;
      (** arousal, contrast, valence_swing, speed, temporal, restating, words_per_sentence, echo,
          valence, concreteness *)
  value : float;
  band : float * float * float;  (** Human 2.5th, 50th and 97.5th percentile. *)
  judged : bool;  (** False for measures shown only. *)
  verdict : verdict;  (** [Within] unless judged and past the band in the harmful direction. *)
}

val min_words : int
(** Below this a text is too short to read for pace and continuity (1,000 words). *)

val has_bands : kind -> string -> bool
(** Whether human ranges exist for this kind and language. *)

val read : lang:string -> kind:kind -> Cohesion.t -> measure list
(** The measures with a human range for this kind and language; none below {!min_words}. *)

val needed : int
(** Judged measures out of range together before a warning: 2. Validated by leaving out whole books
    (storytelling.md §7.2): 2 to 3 % of human chapters. *)

val warned : measure list -> measure list
(** The judged measures out of range, when {!needed} or more are; else none. *)
