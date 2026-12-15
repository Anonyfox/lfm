(** What templates see (5.2): [page] and [site], built from the effective configs and the page
    graph. Pure: the caller supplies the configs. *)

type page_in = { page : Discover.page; config : Config.t }

type t = {
  pages : (Discover.page * Lfm_tmpl.Value.t) list;
      (** Each page with its [page] value, in path order. *)
  site : Lfm_tmpl.Value.t;
  findings : Lfm_base.Diagnostic.t list;
      (** Config keys at the wrong level or with reserved names. *)
  settings : Config.t option;
      (** The site-wide config: [lfm-root.json], or a standalone page's own. *)
  slash : bool;  (** The URL style: its [trailingSlash], default [true]. *)
  base_url : Url.base option;  (** Its [url] without a trailing slash. *)
}

val build : ?check:(Discover.page -> bool) -> root:Config.t option -> page_in list -> t
(** [root] is the site's [lfm-root.json] ([None] for a standalone page, which is a site of one). *)

val served : base_url:Url.base option -> slash:bool -> string -> string
(** Where a page is served, which is its [page.path]: the base URL's path, then the page path in the
    URL style. ["/pricing"] under [https://x.dev/docs] is ["/docs/pricing/"]; the home page is
    ["/docs/"]. *)

val output_file : slash:bool -> string -> string
(** Where a page's HTML goes in the output: [pricing/index.html] or [pricing.html]. *)
