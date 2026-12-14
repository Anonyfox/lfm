(** The command line as data (section 7). The parser, every [--help], the guide and every usage
    error are generated from this one table, so they can never disagree. *)

type flag = {
  long : string;  (** Without dashes: ["json"]. *)
  short : char option;  (** The one-letter form: [-o] for [--out]. Only where it is universal. *)
  value : string option;  (** The value's name, e.g. [Some "URL"]; [None] for a switch. *)
  repeat : bool;  (** It may be given more than once ([--css a.css --css b.css]). *)
  doc : string;
}

type positional = { pname : string; doc : string; many : bool; optional : bool }

(** What [lfm agent] does: its first word. *)
type agent = Attach | Detach | Status | Hook | Wait

(** What [lfm skills] does: print the list or one skill, or [install] them. *)
type skills = Print | Install

(** What [lfm tools] does: one tool (rewrite/tools.md). *)
type tool = Score | Critical | Slop | Read | Shot | Images | Icons | Inspect

type book = Next

(** What [lfm paper] does: fetch a reference. *)
type paper = Cite

(** What a command line asks for: the command, and its action where it has some. Dispatch matches on
    it, so every command and action has its handler by construction. *)
type verb =
  | Init
  | Compile
  | Check
  | Dev
  | Fmt
  | Migrate
  | Config
  | Rules
  | Skills of skills
  | Agent of agent
  | Tools of tool
  | Book of book
  | Paper of paper
  | Version

type action = {
  word : string;  (** The fixed first word: [attach]. *)
  adoc : string;
  verb : verb;
  args : positional list;  (** The positionals after it. *)
  aflags : flag list;  (** Its own flags, besides the command's. *)
  ahelp : string;  (** What its [--help] adds below the usage line. *)
  examples : string list;  (** Real command lines its [--help] shows. *)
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
val intensity : flag
val port : flag
val open_ : flag
val agents : flag
val claude : flag
val global : flag
val force : flag
val write : flag
val harness : flag
val stop : flag
val out : flag
val base : flag
val min_scores : flag
val lhr : flag
val css : flag
val inline : flag
val widths : flag
val after : flag
val scroll : flag
val dark : flag
val reduced : flag
val no_scripts : flag
val scale : flag
val max_score : flag
val kind : flag
val chapter : flag
val show : flag
val dir : flag
val cite_title : flag
val cite_year : flag
val cite_author : flag
val cite_publisher : flag
val shown_at : flag
val sizes : flag
val name : flag
val props : flag

(** {1 Commands} *)

val commands : command list
(** Every command, in the guide's order. *)

val find : string -> command option

val version : command
(** [lfm version], which [lfm --version] runs. *)

val usage : command -> string
(** ["lfm compile [target…] [--strict-warnings] [--json]"]: positionals (or the actions, each with
    its own), then the command's flags in table order, [--json] last. *)

val action_usage : command -> action -> string
(** ["lfm tools score <input> [--min SCORES] … [--json]"]: the action's positionals, its flags, then
    the command's. *)

val find_action : command -> string -> action option

val battery : command -> bool
(** Its actions carry their own flags ([lfm tools]): the bare command shows its help. *)

val retired : (string * string) list
(** Old or guessed command names and the command to run instead: [build] → [compile], … *)
