(** [lfm init]: a page that compiles cleanly, standalone or inside the site it is created in, or a
    site root with its home page. Nothing is overwritten: if any file it would write exists, it
    writes nothing. *)

type plan = { files : (string * string) list; kind : [ `Standalone | `Site_page | `Site ] }

val plan : site:bool -> string -> (plan, Lfm_base.Diagnostic.t list) result
(** What would be written, decided from the folder and what lies above it. *)

val apply : plan -> (unit, string) result

val page_html : string
(** The starter page.html: a page still holding it has not been built yet. *)

val agents : string
(** The AGENTS.md lfm init writes once per site root or standalone page. *)

val ignored : site:bool -> string list
(** The lines of the [.gitignore] lfm init writes: the folders lfm makes, in a site or beside a
    standalone page. *)
