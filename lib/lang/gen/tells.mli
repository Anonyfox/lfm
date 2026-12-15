type t = {
  habits : string list;
  marked : string list;
  stock : string list;
  tells : string list;
  repeated : string list;
  unsourced : string list;
}
(** One language's vocabulary of generated text, with marked habits also listed separately. *)

val parse : string -> t
(** Read the vocabulary in source order. Unknown sections raise [Invalid_argument]. *)
