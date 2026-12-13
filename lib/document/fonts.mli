(** deliverables/document/fonts (rewrite/document.md 5): the static faces of the Look's families,
    read by {!Lfm_office.Sfnt}, and their licences. *)

type face = { file : string; bytes : string; face : Lfm_office.Sfnt.face }
type t = { faces : face list; licences : (string * string) list  (** (file name, bytes) *) }

val folder : string
(** [fonts] *)

val load : dir:string -> shown:string -> t * Lfm_base.Diagnostic.t list
(** Every usable face in [dir]/fonts and every licence file, with [document.fonts] errors for files
    that are no font, variable fonts and faces that forbid embedding, a missing licence, and
    [document.faces] warnings for a second face of one family, weight and style. [shown] is [dir] as
    findings name it. *)

val of_family : t -> string -> face list
val regular : t -> string -> Lfm_office.Sfnt.face option

val want : t -> shown:string -> line:int -> theme:Lfm_office.Theme.t -> Lfm_base.Diagnostic.t list
(** The Look's families held to the folder, at the concept's Look [line]: no regular face is an
    error; no bold, or no italic for the text family, a warning. *)
