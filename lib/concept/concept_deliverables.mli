(** Deliverables (section 12): each product the page sells, planned in the Deliverables section like
    the page. *)

val arts : Concept.t -> (string * Concept_rule.art) list
(** Each planned deliverable's art, by kind (lowercase), as its [Art:] line says. *)

val deliverable_findings :
  kinds:string list -> page_file:string -> last:int -> Concept.t -> Lfm_base.Diagnostic.t list
(** [concept.deliverables] findings for the products the page sells ([kinds]) that the section does
    not plan as it should; [last] is the concept's last line. *)
