(** Links between pages (section 4), checked on the rendered trees of the whole site, and the files
    the page graph generates: [sitemap.xml] and [robots.txt]. *)

type page = {
  path : string;  (** Canonical, in the site's slash form. *)
  file : string;  (** The page's template, for findings. *)
  html : Lfm_tmpl.Html.node list;
}

val check :
  ?par:Lfm_par.t ->
  ?base:string ->
  slash:bool ->
  declared:string list ->
  page list ->
  Lfm_base.Diagnostic.t list
(** [declared]: every string value in the site's config; an external URL must be one of them.
    [base]: the site's own origin and path; links to it are internal. *)

val sitemap : base:string -> page list -> string option
(** The sitemap of every indexable page; [None] without a base URL. *)

val robots : base:string -> string option
(** [robots.txt] with the sitemap line, only when the site sits at its host's root. *)

val unescape : string -> string
(** An attribute value as plain text: the tree holds it HTML-escaped. *)

val scheme : string -> string option
(** A URL's scheme, lowercased: [Some "https"], [Some "mailto"]; [None] for paths. *)
