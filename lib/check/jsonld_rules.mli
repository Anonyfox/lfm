(** The jsonld family: the page's one JSON-LD block, expanded offline ({!Ld}), and what its graph
    says: identities, references, dates, the page's own node, and FAQ answers visitors can read. *)

val block : Lfm_base.Rule.t
(** Also reported where lfm renders a page, for a handwritten block in its templates. *)

val expanded : Ctx.t -> (int * Lfm_base.Json.t list * bool) list
(** Each JSON-LD block of the page: its element, its expanded nodes, and whether it was verified
    (not invalid, and nothing beyond what lfm expands). *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
