(** The brief a page is built from (section 12): the research it stands on (its site's [_research/]
    and its own [research/]) and its concept.md over its site's. Neither is a build input; their
    findings join the report, and their state decides the page's phase. *)

type phase =
  | Research  (** No research yet, or research with findings. *)
  | Design  (** Research is in; the page has no concept.md of its own. *)
  | Implementation  (** The concept is written; page.html is still lfm init's starter. *)
  | Built

type page = {
  path : string;  (** The page's path, ["/pricing"]. *)
  dir : string;
  research : Lfm_research.Research_check.summary;
  research_findings : int;  (** research.* findings on the research it stands on. *)
  concept : Lfm_concept.Concept_check.summary option;
      (** [None]: the page has no concept.md of its own. *)
  starter : bool;  (** page.html is still the one lfm init wrote. *)
  in_site : bool;  (** It belongs to a site, which may hold shared research in [_research/]. *)
  stores_only : bool;
      (** All products can stand without a sales page once built. Papers qualify, books default to
          stores, and other products require [sell: shops]. *)
  phase : phase;
}

val phase_name : phase -> string
(** The name of the phase in reports and stored verdicts. *)

val check :
  ?par:Lfm_par.t ->
  today:Lfm_research.Day.t ->
  root:string option ->
  (Lfm_site.Discover.page
  * Lfm_base.Intensity.t
  * (Lfm_base.Rule_id.t -> Lfm_check.Page.level option)
  * Lfm_site.Config.t)
  list ->
  Lfm_base.Diagnostic.t list * page list
(** The research and concept findings, shared findings included once, and each page’s phase. *)

val to_json : page -> Lfm_base.Json.t
(** The page’s phase and the research and concept summaries for [--json]. *)
