(** Closed word classes per language ([data/classes/<lang>.txt], written for lfm): function words
    and pronouns for content-word overlap, connectives by kind and restating phrases for cohesion
    and explicitness. Entries are words or phrases; a phrase matches whole words in order, and an
    entry ending in an apostrophe (French "l'", Italian "dell'") matches as a prefix ("l'homme"). *)

type kind = Function | Pronoun | Causal | Contrast | Temporal | Additive | Consequence | Restate

val mem : lang:string -> kind -> string -> bool
(** Whether a single word (any case) is one of the class's one-word entries. *)

val mem_normal : lang:string -> kind -> string -> bool
(** {!mem} for a word already lowercased, curly apostrophes straight ({!Freq.normalise} does both).
*)

val find_normal : lang:string -> kind -> string array -> (int * int) list
(** The entries found in a sequence of words (as {!Split.words} gives them, lowercased, curly
    apostrophes straight): each as [(first, past)] word indexes, longest entry first, none
    overlapping, in order. *)

(** {2 A sentence's words, each looked up once for every class} *)

type words

val read : lang:string -> string array -> words
(** Words as {!find_normal} takes them, each resolved once: {!find} and {!is} then ask about any
    class without looking a word up again. *)

val find : words -> kind -> (int * int) list
(** {!find_normal} for read words. *)

val is : words -> kind -> int -> bool
(** Whether word [i] is a one-word entry of the class: {!mem_normal} for read words. *)
