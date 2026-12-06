(** Template source to {!Ast.template}. Anything outside the subset (section 5.4) is an error with
    the fix, at its location; nothing is silently accepted. *)

val parse : file:string -> string -> (Ast.template, Lfm_base.Diagnostic.t) result

val filters : string list
(** The fifteen filters. *)
