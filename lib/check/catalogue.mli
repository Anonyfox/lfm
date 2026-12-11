(** Every family's checks, planned once. Linking this module defines every check rule. *)

val checks : Check.t list
val engine : Engine.t

val run_page : Page.t -> Lfm_base.Diagnostic.t list * Site.summary
(** One page's findings, and what the site rules need of it. *)

val site : ?sitemap:string -> Site.summary list -> Lfm_base.Diagnostic.t list
(** The site rules over the pages' summaries, in page order. *)

val run_site_scored :
  ?par:Lfm_par.t ->
  ?sitemap:string ->
  Page.t list ->
  Lfm_base.Diagnostic.t list * (string * Lighthouse.scores) list
(** {!run_site}, with each page's Lighthouse scores. *)

val run_site : ?par:Lfm_par.t -> ?sitemap:string -> Page.t list -> Lfm_base.Diagnostic.t list
(** Every page's findings, pages in parallel, then the site rules ({!Site}) over the pages'
    summaries: what a compile or a check of a whole site reports. [sitemap]: the sitemap.xml of a
    site lfm did not build, checked against its pages. *)

val levels : Lfm_base.Json.t option -> Lfm_base.Rule_id.t -> Page.level option
(** A page's [rules] config ([{"design.mono": "off"}]) as levels; the schema has already refused
    malformed values, so anything else is the default. *)

type medium =
  | Paper  (** Runs on each printable's paper, through {!paper_engine}. *)
  | Shared of { rule : string; how : string }
      (** The printable judges it with the same detector ([how]) under its own [rule]. *)
  | Screen of string  (** A matter of screens only, and why. *)

val media : (string * medium) list
(** Every check by name, decided for printables: the tests fail for a check missing here, so a new
    rule is decided for every medium when it is added. *)

val on_paper : Check.t list

val paper_engine : Engine.t
(** The checks that run on a printable's paper, planned once. *)
