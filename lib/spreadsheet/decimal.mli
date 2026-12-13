(** Numbers as the decimals they print as. A double holds 2.675 as
    2.67499999999999982236431605997495353221893310546875; its shortest round-trip form is still
    "2.675", the number the author typed and every app shows. Rounding works on that form, so
    ROUND(2.675, 2) is 2.68 as in Excel, without an epsilon that rounds the wrong numbers. *)

val shortest : float -> string * int
(** For a finite non-zero [f]: the fewest significant digits that read back as [|f|] exactly (no
    leading or trailing zeros) and the decimal exponent, so [|f| = 0.DIGITS * 10^exp]. *)

val plain : float -> string
(** [f] in its shortest round-trip form without an exponent, as Go's [FormatFloat(f, 'f', -1, 64)]:
    [0.1], [1e21] as [1000000000000000000000]. *)

type mode =
  | Half_away  (** ROUND: half away from zero. *)
  | Up  (** ROUNDUP: away from zero. *)
  | Down  (** ROUNDDOWN: toward zero. *)

val round : mode -> float -> int -> float
(** [round mode f digits]: [f]'s shortest decimal rounded to [digits] places after the point
    (negative: before it), read back as the nearest double. Non-finite [f] is returned as it is. *)
