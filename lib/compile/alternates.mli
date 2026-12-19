(** A page's language versions (section 4): the pages sharing its [translationKey], which the model
    lists in [page.translations]. *)

val fill :
  site:Lfm_tmpl.Value.t ->
  page:Lfm_tmpl.Value.t ->
  Lfm_html.Html.node list ->
  Lfm_html.Html.node list
(** The head gains a [<link rel="alternate" hreflang>] for each version, the page itself included,
    and [x-default] for the version in the site's language. *)

val handwritten : Lfm_tmpl.Value.t -> Lfm_html.Html.node list -> Lfm_base.Diagnostic.t list
(** [seo.hreflang] at each hreflang link a template writes on a page that has versions. *)

val check :
  report:(Lfm_site.Discover.page -> bool) ->
  Lfm_site.Model.page_in list ->
  Lfm_base.Diagnostic.t list
(** Each translationKey group of the site's pages: a language twice is [config.invalid], a key only
    one page holds [seo.hreflang]; reported for the pages [report] selects. *)
