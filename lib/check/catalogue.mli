(** Every family's checks, planned once. Linking this module defines every check rule. *)

val checks : Check.t list
val engine : Engine.t

val run_page : Page.t -> Lfm_base.Diagnostic.t list * Site.summary
(** One page's findings, and what the site rules need of it. *)

val site : ?sitemap:string -> Site.summary list -> Lfm_base.Diagnostic.t list
(** The site rules over the pages' summaries, in page order. *)

val run_site_scored :
  ?par:Lfm_par.t -> ?sitemap:string -> Page.t list -> Lfm_base.Diagnostic.t list * Site.page list
(** {!run_site}, with what the report says of each page: its Lighthouse scores, its exemptions. *)

val levels : Lfm_base.Json.t option -> Lfm_base.Rule_id.t -> Page.level option
(** A page's [rules] config ([{"design.mono": "off"}]) as levels; the schema has already refused
    malformed values, so anything else is the default. *)

val on_paper : Check.t list
(** The checks that hold on printed documents too ({!Check.media}); a printable adds its own. *)
