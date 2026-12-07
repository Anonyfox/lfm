(** Rules across a site's pages, read from per-page summaries, never trees, so memory stays flat as
    sites grow (6.1): duplicate titles, descriptions and canonicals among indexable pages, and
    Organization and WebSite identities that differ between pages. *)

type summary

val summarize : Ctx.t -> summary
(** What the site rules need of one page, taken before its tree is dropped. *)

val check : summary list -> Lfm_base.Diagnostic.t list
(** In page order; each finding at the level the page that holds it sets. *)

val duplicates : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
