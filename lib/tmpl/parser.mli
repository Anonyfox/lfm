(** Template source to {!Ast.template}. Anything outside the subset (section 5.4) is an error with
    the fix, at its location; nothing is silently accepted. *)

val parse : file:string -> string -> (Ast.template, Lfm_base.Diagnostic.t) result

val keywords : string list
(** Words the expression grammar owns ([and], [not], [in], [if], [none], …): no variable or
    component can take these names. *)

val banned_functions : string list
(** Jinja's functions the subset refuses ([range], [dict], …). *)

val printable_globals : string list
(** What a printable's template has besides [page] and [site] (6.6): no template there binds them.
*)

val dialect_printable : string -> bool
(** Whether a template file is a printable's ([printable.html]), which has the printable dialect:
    {!Func.names} and the [batch] filter. *)

val expression : string -> (Ast.expr, string) result
(** One expression, as a tag holds it, or why it does not parse; where it may be used is not
    checked. *)
