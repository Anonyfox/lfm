(** The concept checks (section 12), on the merged concept (a page's sections over its site's), each
    finding at the file its section came from. *)

(** {2 The counts a section needs, which the brief and the skills quote} *)

val min_voice_notes : int
val min_path_steps : int
val min_rejected : int
val min_facts : int
val min_axes : int
val min_sparks : int
val max_sparks : int
val min_directions : int
val min_spine : int
val min_colors : int
val min_copy : int

(** Where a deliverable's pictures come from, as its plan's [Art:] line says. *)
type art =
  | Drawn  (** Drawn for it: SVG or raster made by the author or the agent. *)
  | Owner  (** The owner's own pictures. *)
  | Licensed  (** Under a licence that allows selling it, recorded beside it. *)
  | Generated  (** Made with an image model. *)
  | No_art  (** None, for a reason the plan gives. *)

val look :
  page:string * string ->
  ?site:string * string ->
  unit ->
  Lfm_palette.Color.t list * string list * (string * art) list
(** The merged palette, type and art for a printable without checking the sales page. *)

type plan = Concept_rule.plan = { media : string; moment : string; interaction : string }
(** What a Spine line plans for its section ([""] where it names nothing). *)

type summary = {
  chosen : string;  (** The chosen direction. *)
  voices : int;  (** Distinct voice IDs cited. *)
  peers : int;
  platforms : int;  (** Distinct platforms among the cited voices. *)
  colors : Lfm_palette.Color.t list;  (** The declared palette. *)
  families : string list;  (** As written: a family or a stack. *)
  imagery : int;  (** Planned images; rows waiting on an Open: line are left out. *)
  images : (string * Lfm_base.Image_kind.t) list;
      (** Every Imagery row with a kind: its Image cell and its Kind, in order. *)
  open_questions : int;
  use : string list;  (** Exact phrases the Copy section requires. *)
  avoid : string list;  (** And forbids. *)
  art : (string * art) list;  (** Each planned deliverable's art, by kind (lowercase). *)
  spine : plan list;  (** Each Spine line's plan, in order. *)
}

type source = file:string -> string -> bool
(** Whether a relative link written in [file] names an existing file inside the site. *)

val run :
  research:Lfm_research.Research_check.stack ->
  intensity:Lfm_base.Intensity.t ->
  ?source:source ->
  ?deliverables:string list ->
  ?page_optional:bool ->
  page:string * string ->
  ?site:string * string ->
  unit ->
  Lfm_base.Diagnostic.t list * summary
(** A page's concept.md ([path, text]) over its site's: format, evidence, open questions, defaults
    and ground, against the research the page stands on and its effective [intensity]. A balanced or
    immersive page's Spine plans media, moment and interaction per section; a raised level needs a
    cited [Intensity reason:]. Without [source], relative links are not checked. [deliverables]: the
    products the page sells (its folders in deliverables/), each planned in the Deliverables section
    ([concept.deliverables]). [page_optional]: every product sells in shops, so the page itself is
    optional; a concept that plans only them (Deliverables, no page section) is not missing the
    page's sections, nor held to the share of the research a page's concept cites. *)
