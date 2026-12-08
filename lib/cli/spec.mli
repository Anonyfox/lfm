(** The command line as data (section 7). The parser, every [--help], the guide and every usage
    error are generated from this one table, so they can never disagree. *)

type flag = {
  long : string;  (** Without dashes: ["json"]. *)
  value : string option;  (** The value's name, e.g. [Some "URL"]; [None] for a switch. *)
  doc : string;
}

type positional = { pname : string; doc : string; many : bool; optional : bool }

(** What [lfm agent] does: its first word. *)
type agent = Attach | Detach | Status | Hook | Wait

(** What [lfm skills] does: print the list or one skill, or [install] them. *)
type skills = Print | Install

(** What a command line asks for: the command, and its action where it has some. Dispatch matches on
    it, so every command and action has its handler by construction. *)
type verb =
  | Init
  | Compile
  | Check
  | Dev
  | Fmt
  | Config
  | Rules
  | Skills of skills
  | Agent of agent
  | Version

type action = {
  word : string;  (** The fixed first word: [attach]. *)
  adoc : string;
  verb : verb;
  args : positional list;  (** The positionals after it. *)
}

type command = {
  name : string;
  summary : string;  (** One line, for the guide. *)
  default : verb option;
      (** What the command does without an action word; [None] when it needs one. *)
  positionals : positional list;  (** Those of [default]. *)
  actions : action list;  (** Fixed first words such as [agent attach]; empty when free. *)
  flags : flag list;
  doc : string;  (** What [--help] adds below the usage line. *)
}

(** {1 Flags}

    Every flag code reads, so a lookup names a flag that exists. *)

val json : flag
val strict : flag
val site : flag
val origin : flag
val source : flag
val lang : flag
val port : flag
val open_ : flag
val agents : flag
val claude : flag
val global : flag
val force : flag
val harness : flag
val stop : flag

(** {1 Commands} *)

val commands : command list
(** Every command, in the guide's order. *)

val find : string -> command option

val version : command
(** [lfm version], which [lfm --version] runs. *)

val usage : command -> string
(** ["lfm compile [target…] [--strict-warnings] [--json]"]: positionals (or the actions, each with
    its own), then the command's flags in table order, [--json] last. *)

val retired : (string * string) list
(** Old or guessed command names and the command to run instead: [build] → [compile], … *)
