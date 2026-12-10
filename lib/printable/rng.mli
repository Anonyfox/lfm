(** The generators' randomness: SplitMix64, seeded by the template, so a printable renders the same
    puzzles on every machine and every build. Not for anything secret. *)

type t

val make : int -> t

val int : t -> int -> int
(** [int r n]: uniform in [0, n), [n >= 1], without modulo bias. *)

val perm : t -> int -> int array
(** A uniform permutation of [0 … n-1]. *)

val shuffle : t -> 'a array -> unit
