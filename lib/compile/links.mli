(** Links between pages (section 4), checked on the rendered trees of the whole site, and the files
    the page graph generates: [sitemap.xml] and [robots.txt]. *)

type page = {
  path : string;  (** Where the page is served ({!Lfm_site.Model.served}). *)
  file : string;  (** The page's template, for findings. *)
  html : Lfm_html.Html.node list;
}

val check :
  ?par:Lfm_par.t ->
  ?base:Lfm_site.Url.base ->
  ?unread:string list ->
  ?free:(string -> bool) ->
  slash:bool ->
  declared:(string -> bool) ->
  page list ->
  Lfm_base.Diagnostic.t list
(** [free]: a freebie's page, whose orphan finding says so. [declared]: every string value in the
    site's config; an external URL must be one of them. [unread]: where pages are served that exist
    but did not render (their own error says why): links to them are not unknown, and their
    fragments go unchecked. [base]: the site's base URL. Links to its origin are root paths; a root
    path outside its path is another site on the same host, as external as any other. *)

val sitemap :
  ?lastmod:(string -> string option) -> base:Lfm_site.Url.base option -> page list -> string option
(** The sitemap of every indexable page, each with the day [lastmod] gives its path, if any; [None]
    without a base URL. *)

val robots : base:Lfm_site.Url.base option -> string option
(** [robots.txt] with the sitemap line, only when the site sits at its host's root. *)

val scheme : string -> string option
(** A URL's scheme, lowercased: [Some "https"], [Some "mailto"]; [None] for paths. *)
