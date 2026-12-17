(** The concept's sections, each checked for its decision in its shape (section 12), and the
    evidence, open questions, defaults and placeholders across them. *)

val open_findings : Concept.t -> Lfm_base.Diagnostic.t list
(** Every ["Open: <question>"] in a file of sections (a product's plan, a listing.md), as
    [concept.open] at its line: the owner's questions stay in every report until answered. *)

val style : Concept_rule.ctx -> Concept.t -> Lfm_palette.Color.t list * string list

val check :
  ?spread:bool ->
  page_file:string ->
  research:Lfm_research.Research_check.stack ->
  intensity:Lfm_base.Intensity.t ->
  ?source:Concept_rule.source ->
  Concept.t ->
  Lfm_base.Diagnostic.t list * Concept_rule.summary
(** The merged concept's findings, in line order, and its summary (without deliverables' art).
    [spread] (default true): hold the citations to the share of the research a page's concept cites;
    a concept planning only products does not cite that much. *)
