(** The skills (section 11): Agent Skills SKILL.md files embedded in the binary, [[.Name]] filled
    from lfm's own constants, stamped with the version and a digest of their text, printed and
    installed where agents load skills. *)

val lifecycle : string list

val topics : unit -> string list
(** Every skill's topic, in the order a project uses them. *)

val data : version:string -> (string * string) list
(** What [[.Name]] placeholders stand for. *)

val fill : data:(string * string) list -> string -> (string, string) result
(** Every [[key]] replaced; an unknown key or an unclosed placeholder is an error. *)

type skill = { topic : string; name : string; description : string; text : string }

val render : version:string -> string -> (skill, string) result
val all : version:string -> skill list
val get : version:string -> string -> skill option

val root : string
(** The root SKILL.md agents fetch from lfm.cash, as built into this binary. *)

val frontmatter : string -> (string * string, string) result
(** A SKILL.md's name and description. *)

val stamp : string -> version:string -> string

(** {1 Copies on disk} *)

val agents_dir : string
(** [.agents/skills]: Codex, Cursor, OpenCode, Gemini CLI and GitHub Copilot. *)

val claude_dir : string
(** [.claude/skills]: Claude Code. *)

type state =
  | Current  (** Identical to what this binary prints. *)
  | Outdated  (** Untouched, printed by another lfm. *)
  | Modified  (** Changed after lfm wrote it. *)
  | Foreign  (** Not written by lfm: no stamp. *)

type copy = { name : string; path : string; version : string; state : state }

val state_name : state -> string
val inspect : string -> want:string -> string * state

val scan : version:string -> string -> (copy list, string) result
(** The lfm-* skills in one skills folder; an unreadable copy is an error. *)

val find : version:string -> string -> copy list
(** The lfm skills an agent working in a folder may load: its skill folders and every folder's above
    it, each counted once however it is reached. *)

val outdated_notes : ?show:(string -> string) -> copy list -> (string * string) list
(** For each folder holding copies an older lfm wrote, the folder and one note naming the
    [lfm skills install] that updates them; [show] spells the paths (default: as they are). *)

(** What an install did to one skill. *)
type action =
  | Created
  | Unchanged
  | Updated  (** An untouched copy another lfm wrote. *)
  | Replaced  (** A changed or foreign copy, with [force]. *)
  | Kept  (** A changed or foreign copy, without [force]. *)
  | Removed  (** An untouched copy of a skill lfm no longer has. *)

val action_name : action -> string
(** ["created"], ["unchanged"], …: as reports print it. *)

type change = { cname : string; cpath : string; action : action; reason : string }

val install : version:string -> force:bool -> string -> (change list, string) result
(** Every skill into a skills folder. Created, unchanged, updated, kept (changed in the project or
    not written by lfm; [force] replaces), and untouched copies of skills lfm no longer has removed.
    Writes are atomic; other files in a skill folder are never touched. *)

type folder = { rel : string; readers : string; why : string }

val readers : string -> string

val choose :
  version:string -> agents:bool -> claude:bool -> claude_code:bool -> string -> folder list
(** Where [lfm skills install] writes: as asked; else where lfm skills already are; else
    [.claude/skills] when Claude Code runs this or the project has only a [.claude] folder; else
    [.agents/skills]. *)
