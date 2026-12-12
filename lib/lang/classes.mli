(** Closed word classes per language ([data/classes/<lang>.txt], written for lfm): function words
    and pronouns for content-word overlap, connectives by kind and restating phrases for cohesion
    and explicitness. Entries are words or phrases; a phrase matches whole words in order, and an
    entry ending in an apostrophe (French "l'", Italian "dell'") matches as a prefix ("l'homme"). *)

type kind = Function | Pronoun | Causal | Contrast | Temporal | Additive | Consequence | Restate

val kinds : kind list
val name : kind -> string

val languages : string list
(** The languages with classes. *)

val mem : lang:string -> kind -> string -> bool
(** Whether a single word (any case) is one of the class's one-word entries. *)

val find : lang:string -> kind -> string array -> (int * int) list
(** The entries found in a sequence of words (as {!Split.words} gives them, any case): each as
    [(first, past)] word indexes, longest entry first, none overlapping, in order. *)

val mem_normal : lang:string -> kind -> string -> bool
(** {!mem} for a word already lowercased, curly apostrophes straight ({!Freq.normalise} does both).
*)

val find_normal : lang:string -> kind -> string array -> (int * int) list
(** {!find} for words already lowercased, curly apostrophes straight. *)
