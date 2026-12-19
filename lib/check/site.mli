(** Rules across a site's pages, read from per-page summaries, never trees, so memory stays flat as
    sites grow (6.1): duplicate titles, descriptions and canonicals among indexable pages, and
    Organization and WebSite identities that differ between pages. *)

type summary

val prose : Ctx.t -> string * (string * Lfm_base.Diagnostic.location) list
(** A page's running prose as copy.machine reads it: its language (the page's own, else told from
    its text) and each block with where it is. *)

val summarize : Ctx.t -> summary
(** What the site rules need of one page, taken before its tree is dropped. *)

type page = {
  name : string;  (** Its URL's path, else its file. *)
  scores : Lighthouse.scores;
  reasons : int;  (** Elements data-reason exempts: the report counts them, so overuse shows. *)
}
(** What a report says of each page. *)

val page : summary -> page

val check : ?model:Lfm_lang.Machine_model.t option -> summary list -> Lfm_base.Diagnostic.t list
(** In page order; each finding at the level the page that holds it sets. *)

val sitemap : summary list -> string -> Lfm_base.Diagnostic.t list
(** A sitemap.xml of a site lfm did not build, against its pages: [seo.sitemap] and [seo.lastmod].
*)

val alternates : summary list -> Lfm_base.Diagnostic.t list
(** [seo.hreflang] across the pages: each code a language, none twice, the page itself listed, and
    every linked page this check reads linking back. *)

val dates : ?fix:string -> summary -> string option -> Lfm_base.Diagnostic.t list
(** [seo.lastmod] for one page: its WebPage or Article dateModified against the day its sitemap
    entry gives, if any. A compile passes each page's [updated]. *)

val machine_finding :
  justify:bool ->
  Lfm_lang.Machine.analysis ->
  (string * Lfm_base.Diagnostic.location) array ->
  (Lfm_base.Diagnostic.location * string * string) option
(** A likely estimate as a finding: its location (the strongest passage), message and fix, for a
    text whose blocks are given with their locations. [justify] adds the data-reason hint, for
    pages. *)

val site_sentences : string -> string list
(** Sentences as the site rules split them. *)

val triplet_endings : string list -> bool list
(** Which sentences end in three listed items ("X, Y and Z"). *)

val triplet_message : total:int -> scope:string -> limit:int -> string -> string
val triplet_fix : string
val triplets : Lfm_base.Rule.t
val hreflang : Lfm_base.Rule.t
val machine : Lfm_base.Rule.t
