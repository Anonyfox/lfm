(** The shared copy engine's rules and tells (section 13), as Go lfm shipped them. *)

type rule = {
  id : string;
  language : string;  (** [any], [en] or [de]. *)
  error : bool;
  pattern : string;  (** Go RE2 syntax, matched case-insensitively on normalised text. *)
  reason : string;
  fix : string;
  example : string;  (** Text the rule must report. *)
  quiet : string;  (** Nearby text it must not. *)
  min : int;
  kind : string;  (** [""], [sentence], [source], [dash], [duplicate] or [rhythm]. *)
}

type tell = { min : int; keys : string list; pattern : string }

val rules : rule list
val tells : tell list
