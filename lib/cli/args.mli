(** Parses argv against {!Spec}. Usage errors are findings like any other: what was wrong, the fix,
    and the usage line, so an agent corrects itself in one step (section 7). *)

type parsed = {
  command : Spec.command;
  action : string option;  (** The fixed first word, for commands with [actions]. *)
  positionals : string list;
  flags : (string * string option) list;  (** Each given flag with its value. *)
}

type t =
  | Guide of { json : bool }  (** Bare [lfm], or [lfm --help]. *)
  | Help of { command : Spec.command; json : bool }  (** [lfm <command> --help]. *)
  | Run of parsed
  | Usage_error of { command : Spec.command option; json : bool; finding : Lfm_base.Diagnostic.t }

val wants_json : string list -> bool
(** Whether the arguments ask for JSON ([--json] or [--json=…]), however broken the rest is. *)

val parse : string list -> t
(** The arguments after the program name. *)

val has : parsed -> string -> bool
val value : parsed -> string -> string option
