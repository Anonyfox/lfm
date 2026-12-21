(** Words of one string, such as an embedded word list, mapped to ints. The table holds where each
    word sits in the string, not a copy of it: one unboxed array, so building it allocates no block
    per word and the collector has nothing in it to scan, and a lookup compares bytes in place. *)

type t

val create : ?words:int -> string -> t
(** An empty table over the string its words are byte ranges of, with room for [words] words before
    it grows. *)

val add : t -> keep:[ `First | `Last ] -> int -> int -> int -> unit
(** [add t ~keep off len v] maps the word at [off], [len] bytes long, to [v]; a word already there
    keeps its first value or takes the last. *)

val find : t -> string -> int
(** The word's value, or [-1] when it is not in the table. *)

val length : t -> int
(** How many distinct words the table holds. *)
