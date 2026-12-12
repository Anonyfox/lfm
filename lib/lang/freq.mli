(** How common a word is, from wordfreq's lists (CC BY-SA 4.0, see [data/freq/LICENSE.md]) for the 8
    languages of copy.machine. The reader model reads processing cost and plain wording from it. *)

val languages : string list
(** The languages with a list: en, de, fr, es, it, pt, nl, pl. *)

val floor : float
(** The rarest Zipf value a list holds (3.0): a word missing from a list is rarer than this. *)

val zipf : lang:string -> string -> float option
(** The word's Zipf frequency: log10 of its uses per billion words, about 1 (rare) to 7.5 ("the",
    "die"). Looked up as wordfreq normalises: lowercase, digits as 0, curly apostrophes straight.
    [None] when the word is rarer than {!floor} or the language has no list. *)

val attribution : string
(** The credit CC BY-SA asks for, in one line: what, by whom, under which licence, changed how. *)

val normalise : string -> string
(** A word as the lists hold it: lowercase, sharp s as ss, digits as 0, curly apostrophes straight.
*)

val zipf_normal : lang:string -> string -> float option
(** {!zipf} for a word already in {!normalise}'s form. *)
