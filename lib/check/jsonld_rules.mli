(** The jsonld family: the page's one JSON-LD block, expanded offline ({!Ld}), and what its graph
    says: identities, references, dates, the page's own node, and FAQ answers visitors can read. *)

val block : Lfm_base.Rule.t
val graph : Lfm_base.Rule.t

val identity : Lfm_base.Rule.t
(** Also reported where lfm renders a page, for a handwritten block in its templates. *)

val expanded : Ctx.t -> (int * Lfm_base.Json.t list * bool) list
(** Each JSON-LD block of the page: its element, its expanded nodes, and whether it was verified
    (not invalid, and nothing beyond what lfm expands). *)

val identities : Ctx.t -> ([ `Organization | `Website ] * string * string list * int) list
(** Each Organization (with its name, url and logo) and WebSite the page describes with an @id, and
    the block it is in: what site rules compare across pages. *)

val modified : Ctx.t -> (string * int) list
(** Each dateModified of the page's WebPage, Article or kin, with its block. *)

val calendar : string -> (string * float) option
(** An ISO 8601 calendar date or date-time: its day and its instant. *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
