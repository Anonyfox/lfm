(** The conditions of SUMIF, COUNTIFS and the other *IF(S) functions: [">=100"], ["Food"], ["<>"],
    ["Fo*"], a number, a logical. Text compares case-insensitively; [=] and [<>] take wildcards. *)

val compile : Value.t -> Value.t -> bool
(** [compile criterion] is the test a cell passes. [criterion] is a single value. *)

val text_key : Value.t -> string option
(** The folded text a criterion matches exactly, as ["Rent"] or ["=Rent"] do, which a grid's text
    index answers without a scan; criteria with operators, wildcards, numbers or logicals have none.
*)
