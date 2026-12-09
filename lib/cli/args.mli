(** Parses argv against {!Spec}. Usage errors are findings like any other: what was wrong, the fix,
    and the usage line, so an agent corrects itself in one step (section 7). *)

type parsed = {
  command : Spec.command;
  verb : Spec.verb;  (** The command, and its action where it has some. *)
  positionals : string list;
  flags : (string * string option) list;  (** Each given flag with its value. *)
}

type t =
  | Guide of { json : bool }  (** Bare [lfm], or [lfm --help]. *)
  | Help of { command : Spec.command; action : Spec.action option; json : bool }
      (** [lfm <command> --help], or [lfm tools score --help] for one action; a bare [lfm tools]. *)
  | Run of parsed
  | Usage_error of { command : Spec.command option; json : bool; finding : Lfm_base.Diagnostic.t }

val wants_json : string list -> bool
(** Whether the arguments ask for JSON ([--json] or [--json=…]), however broken the rest is. *)

val parse : string list -> t
(** The arguments after the program name. *)

val has : parsed -> Spec.flag -> bool
(** Whether the flag was given. *)

val value : parsed -> Spec.flag -> string option
(** The value given with a flag that takes one (the first, for a repeatable flag). *)

val values : parsed -> Spec.flag -> string list
(** Every value given with a repeatable flag, in order. *)
