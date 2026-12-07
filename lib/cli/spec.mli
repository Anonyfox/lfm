(** The command line as data (section 7). The parser, every [--help], the guide and every usage
    error are generated from this one table, so they can never disagree. *)

type flag = {
  long : string;  (** Without dashes: ["json"]. *)
  value : string option;  (** The value's name, e.g. [Some "URL"]; [None] for a switch. *)
  doc : string;
}

type positional = { pname : string; doc : string; many : bool; optional : bool }

type command = {
  name : string;
  summary : string;  (** One line, for the guide. *)
  positionals : positional list;
  actions : (string * string) list;
      (** Fixed first words such as [agent attach]; empty when free. *)
  flags : flag list;
  doc : string;  (** What [--help] adds below the usage line. *)
}

val json : flag
val harness : flag
val stop : flag
val strict : flag
val site : flag
val origin : flag

val source : flag
(** The flags code reads, so a lookup names a flag that exists. *)

val commands : command list
(** Every command, in the guide's order. *)

val find : string -> command option

val version : command
(** [lfm version], which [lfm --version] runs. *)

val usage : command -> string
(** ["lfm compile [target…] [--strict-warnings] [--json]"]: positionals, then the command's flags in
    table order, [--json] last. *)

val retired : (string * string) list
(** Old or guessed command names and the command to run instead: [build] → [compile], … *)
