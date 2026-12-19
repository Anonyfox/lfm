(** Feeds (section 4): a page with [feed: true] gets an Atom feed of its child pages at [feed.xml]
    in its folder, newest [updated] first, and a link to it in its head. *)

val wanted : Lfm_tmpl.Value.t -> bool
(** The page asks for a feed. *)

val fill : page:Lfm_tmpl.Value.t -> Lfm_html.Html.node list -> Lfm_html.Html.node list
(** The head gains [<link rel="alternate" type="application/atom+xml">] to the page's feed, unless
    the template links a feed itself. *)

val files :
  base:Lfm_site.Url.base option ->
  (Lfm_site.Discover.page * Lfm_tmpl.Value.t) list ->
  (string * string) list
(** Each feed as (output path, XML), for the pages that ask for one. *)

val check :
  base:Lfm_site.Url.base option ->
  report:(Lfm_site.Discover.page -> bool) ->
  loaded:Lfm_site.Model.page_in list ->
  (Lfm_site.Discover.page * Lfm_tmpl.Value.t) list ->
  Lfm_base.Diagnostic.t list
(** [config.invalid]: a feed without a base URL or without children, at its key; a child without
    [updated], at its [lfm.json]. *)
