(** The copy family on pages (section 13): the shared engine's rules ({!Copy_engine}) over the
    page's copy, read block by block from the browser's tree; the project's bans and requirements
    ([copyBans], [copyRequires]); placeholders; and actions named by a generic label. *)

type segment = { el : int; text : string; timed : bool }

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

val page_language : Ctx.t -> string
(** The page's [lang], or [""]. *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
