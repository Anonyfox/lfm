(** The reader model's verdicts (rewrite/storytelling.md): a text's cohesion counts set against the
    range of human text of the same kind and language ({!Reader_bands}), flagged only where the
    probe showed a measure separates human from generated text, only in that direction, and only
    past the 5th or 95th percentile of human text. *)

type kind = Fiction | Prose

val kind_of_string : string -> kind option

type verdict = Low | Within | High

type measure = {
  name : string;
      (** echo, speed, contrast, temporal, words_per_sentence, restating, arousal, valence_swing;
          valence and concreteness are shown, never judged. *)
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

val needed : kind -> int
(** How many measures must be out of range together for a warning: 3 of fiction's 8, 2 of prose's 3.
*)

val warned : kind -> measure list -> measure list
(** The measures to warn about: those outside the human range, when {!needed} or more are. In the
    probe (storytelling.md §7.1) one fiction measure out of range happens in about a fifth of human
    chapters, three in 1 to 2 %, and in every chapter of the generated novel. *)
