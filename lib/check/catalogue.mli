(** Every family's checks, planned once. Linking this module defines every check rule. *)

val checks : Check.t list
val engine : Engine.t

val run_site : ?par:Lfm_par.t -> ?sitemap:string -> Page.t list -> Lfm_base.Diagnostic.t list
(** Every page's findings, pages in parallel, then the site rules ({!Site}) over the pages'
    summaries: what a compile or a check of a whole site reports. [sitemap]: the sitemap.xml of a
    site lfm did not build, checked against its pages. *)

val levels : Lfm_base.Json.t option -> Lfm_base.Rule_id.t -> Page.level option
(** A page's [rules] config ([{"design.mono": "off"}]) as levels; the schema has already refused
    malformed values, so anything else is the default. *)
