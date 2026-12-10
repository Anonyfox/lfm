(** concept.md (section 12): fixed sections in a fixed order, free content inside them. Decisions
    cite research by ID: [V012], [P003] for a page's research, [SV012], [SP003] for its site's. A
    site root's concept.md holds the sections every page shares; a page's concept inherits each
    section it omits, and a section it writes replaces the site's whole. *)

val file : string

type spec = { name : string; optional : bool }

val sections : spec list
(** The sections of concept.md, in order. *)

type line = { n : int; text : string }

type section = {
  name : string;
  file : string;  (** The concept.md it was written in: the page's or the site's. *)
  line : int;
  lines : line list;  (** Non-empty lines, without the heading. *)
}

type t = { title : string; order : section list }

val parse_format :
  heading:string ->
  what:string ->
  specs:spec list ->
  file:string ->
  string ->
  t * Lfm_research.Md.problem list * int
(** A file of fixed sections in a fixed order under a title line [heading ^ name]: concept.md, a
    shop's listing.md. Its sections, its format problems (a missing title, order, unknown and
    repeated sections, text outside a section) and its number of lines; [what] names the title's
    placeholder in the message. *)

val parse : file:string -> string -> t * Lfm_research.Md.problem list * int
(** One file's sections (each recording [file]), its format problems (order, unknown and repeated
    sections, text outside a section) and its number of lines. Missing sections are judged on the
    merged concept ({!missing}). *)

val missing : t -> last_line:int -> Lfm_research.Md.problem list
(** The required sections a concept judged whole lacks, each at [last_line]. *)

val merge : site:t -> t -> t
val find : t -> string -> section option

val citations : string -> Lfm_research.Research.Id.t list
(** The research IDs cited, in order: [V012], [P003], [SV012], [SP003] as whole words. *)

val ids : string -> [ `Voice | `Peer ] -> Lfm_research.Research.Id.t list
(** The distinct voice (V, SV) or peer (P, SP) IDs cited. *)

val items : section -> line list
(** List items ("- " or "1. "), continuation lines joined. *)

val head : section -> int -> string
val numbered : section -> bool
val text : section -> string

type row = { rn : int; cells : string list }

val table : section -> string list -> row list * bool
(** The data rows of the section's table, and whether its header is these columns. *)

val field : section -> string -> (string * int) option
(** A "Label: value" line's value and line. *)
