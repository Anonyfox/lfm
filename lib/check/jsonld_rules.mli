(** The jsonld family: the page's one JSON-LD block, expanded offline ({!Ld}), and what its graph
    says: identities, references, dates, the page's own node, and FAQ answers visitors can read. *)

val block : Lfm_base.Rule.t
(** Also reported where lfm renders a page, for a handwritten block in its templates. *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
