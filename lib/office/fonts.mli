(** A deliverable's fonts folder (spec/document.md 5): the static faces of the Look's families, read
    by {!Sfnt}, and their licences. Documents and decks share it; each names its own rules. *)

type rules = {
  fonts : Lfm_base.Rule.t;  (** What makes the files unusable: errors. *)
  faces : Lfm_base.Rule.t;  (** Missing styles and duplicates: warnings. *)
}

type face = { file : string; bytes : string; face : Sfnt.face }
type t = { faces : face list; licences : (string * string) list  (** (file name, bytes) *) }

val folder : string
(** [fonts] *)

val load : rules:rules -> dir:string -> shown:string -> t * Lfm_base.Diagnostic.t list
(** Every usable face in [dir]/fonts and every licence file, with [document.fonts] errors for files
    that are no font, variable fonts and faces that forbid embedding, a missing licence, and
    [document.faces] warnings for a second face of one family, weight and style. [shown] is [dir] as
    findings name it. *)

val of_family : t -> string -> face list

val link : face -> string
(** Where a page lfm lays out loads the face from, relative to its base. *)

val linked : t -> string list -> (string * string) list
(** The families' faces as such a page's files: each {!link} and its bytes. *)

val regular : t -> string -> Sfnt.face option

val set_in : t -> Theme.t -> Sfnt.face option * Sfnt.face option
(** The regular faces the Look sets text and headings in: the heading face only when the Look names
    a heading family of its own. *)

val files : t -> folder:string -> string list -> (string * string) list
(** The faces of the [families] used and every licence, inside [folder]: what a download ships so
    the files show as designed. *)

val want :
  t ->
  rules:rules ->
  shown:string ->
  concept:string ->
  line:int ->
  theme:Theme.t ->
  Lfm_base.Diagnostic.t list
(** The Look's families held to the folder, at the [concept] file's Look [line]: no regular face is
    an error; no bold, or no italic for the text family, a warning. *)
