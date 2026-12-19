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
(** Print the report as JSON. *)

val licenses : flag
(** [lfm version --licenses]: the third-party notices built into the binary. *)

val strict : flag
(** Fail on warnings or an unfinished build. *)

val site : flag
(** Create a site root with a shared folder. *)

val origin : flag
(** The origin to use when judging a loopback URL. *)

val source : flag
(** The source folder for a served page. *)

val lang : flag
val profile : flag

val rules : flag
(** The input text's BCP 47 language tag. *)

val intensity : flag
(** The design intensity to judge. *)

val port : flag
(** The preview port, zero to choose an available port. *)

val open_ : flag
(** Open the preview in the default browser. *)

val agents : flag
(** Install project skills under [.agents]. *)

val claude : flag
(** Install project skills under [.claude]. *)

val global : flag
(** Install skills under the user's home. *)

val force : flag
(** Replace locally modified copies. *)

val write : flag
(** Apply a clean migration plan. *)

val harness : flag
(** The hook's harness id. *)

val pre : flag
(** Open a tool call before it runs. *)

val stop : flag
(** Check the gate at the end of the turn. *)

val out : flag
(** The destination file or folder, [-] for stdout. *)

val base : flag
(** The base for relative links in stdin. *)

val min_scores : flag
(** The minimum acceptable Lighthouse scores. *)

val lhr : flag
(** Emit Lighthouse's own report format. *)

val css : flag
(** An additional stylesheet, repeatable. *)

val inline : flag
(** Print the page with critical CSS inlined. *)

val widths : flag
(** The viewports to render. *)

val after : flag
(** Milliseconds to run scripts after load. *)

val scroll : flag
(** Capture a frame every half screen. *)

val dark : flag
(** Request dark mode. *)

val reduced : flag
(** Request reduced motion. *)

val no_scripts : flag
(** Render the page as served. *)

val scale : flag
(** Device pixels per CSS pixel. *)

val max_score : flag
(** The score at which to flag a passage. *)

val kind : flag
(** The genre to judge. *)

val chapter : flag
(** The chapter number to prepare. *)

val show : flag
(** The cast or canon entry to look up in the plan and ledger. *)

val dir : flag
(** The page whose paper takes the reference. *)

val cite_title : flag
(** The reference title when missing from the source. *)

val cite_year : flag
(** The publication year when missing from the source. *)

val cite_author : flag
(** An author of the reference, repeatable in order. *)

val cite_publisher : flag
(** The publisher when missing from the source. *)

val shown_at : flag
(** The image's display width in CSS pixels. *)

val sizes : flag
(** The image's sizes attribute for choosing variant widths. *)

val name : flag
(** The web app manifest's site name. *)

val props : flag
(** CSS properties to inspect. *)

(** {1 Commands} *)

val commands : command list
(** Every command, in the guide's order. *)

val find : string -> command option
(** The command with this name, [None] if unknown. *)

val version : command
(** [lfm version], which [lfm --version] runs. *)

val usage : command -> string
(** ["lfm compile [target…] [--strict-warnings] [--json]"]: positionals (or the actions, each with
    its own), then the command's flags in table order, [--json] last. *)

val action_usage : command -> action -> string
(** ["lfm tools score <input> [--min SCORES] … [--json]"]: the action's positionals, its flags, then
    the command's. *)

val find_action : command -> string -> action option
(** The action with this word, [None] if the command has no such action. *)

val battery : command -> bool
(** Its actions carry their own flags ([lfm tools]): the bare command shows its help. *)

val retired : (string * string) list
(** Old or guessed command names and the command to run instead: [build] → [compile], … *)
