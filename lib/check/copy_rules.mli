(** The copy family on pages (section 13): the shared engine's rules ({!Copy_engine}) over the
    page's copy, read block by block from the browser's tree; the project's bans and requirements
    ([copyBans], [copyRequires]); placeholders; and actions named by a generic label. *)

type segment = { el : int; text : string; timed : bool }

val written : Ctx.t -> segment list -> segment list
(** The copy as its author wrote it: on paper, where a loop prints the same text on many pages, each
    distinct text once; on screens, as it is. *)

val segments :
  ?quotes:bool ->
  ?tables:bool ->
  ?furniture:bool ->
  ?reasoned:bool ->
  ?scope:Selector.t ->
  Dom.t ->
  segment list
(** The page's own copy, block by block. [quotes]: include quotations; [tables]: leave tables out;
    [furniture]: include headers, footers and navigation (the default); [reasoned]: only the copy
    under [data-reason] instead of all copy outside it; [scope]: only text inside elements the
    selector matches. *)

val config : Lfm_base.Rule.t
(** [copy.config]: an entry of [copyBans], [copyRequires] or [copyAllow] lfm cannot apply. *)

val allowable : string list
(** The rules [copyAllow] can name: the shared engine's. *)

val answered : Ctx.t -> ('a list, string) result -> 'a list
(** The copy engine's answer, or [[]] with an [lfm.internal] finding when it could not give one. *)

val engine_finding : Copy_engine.hit -> Lfm_base.Rule.t * string * string
(** A hit of the shared copy engine as a finding: its rule, message and fix. *)

val placeholders : ?photos:bool -> string array -> (int * string) list
(** Each text's first placeholder (lorem ipsum, TODO, "your headline here"), by index; one already
    found in an earlier text is not told again. File names are not read as placeholders. [photos]
    (the default) also reads the label of a picture still to come; a printed form or a text file,
    which may offer room for a photo, turns it off. *)

val ban_rule : Page.ban -> Lfm_base.Rule.t
(** The rule a [copyBans] entry reports under: [copy.banned] for an error, [copy.avoided] else. *)

val ban_message : Page.ban -> string -> string * string
(** A ban's finding for the wording found: its message and fix. *)

val placeholder : Lfm_base.Rule.t
val placeholder_fix : string

val page_language : Ctx.t -> string
(** The page's [lang], or [""]. *)

val language : string Ctx.Fact.t
(** The language the copy rules read the page in ({!Copy_engine.language}): its [lang], else the
    language its copy is written in; it chooses the language pack of copy.actions and the design
    rules' proof claims and stock headings. *)

val checks : Check.t list
