(** What templates see (5.2): [page] and [site], built from the effective configs and the page
    graph. Pure: the caller supplies the configs. *)

type page_in = { page : Discover.page; config : Config.t }

type t = {
  pages : (Discover.page * Lfm_tmpl.Value.t) list;
      (** Each page with its [page] value, in path order. *)
  site : Lfm_tmpl.Value.t;
  findings : Lfm_base.Diagnostic.t list;
      (** Config keys at the wrong level or with reserved names. *)
}

val build : root:Config.t option -> page_in list -> t
(** [root] is the site's [lfm-root.json] ([None] for a standalone page, which is a site of one). *)

val canonical : slash:bool -> string -> string
(** ["/pricing"] in the site's URL style: ["/pricing/"] or ["/pricing"]; ["/"] stays. *)

val slash : Config.t option -> Config.t -> bool
(** The site's URL style: [trailingSlash] of the root (or the standalone page), default [true]. *)

val base_url : Config.t option -> string
(** The site's base URL without a trailing slash; [""] when the config has none. *)

val output_file : slash:bool -> string -> string
(** Where a page's HTML goes in the output: [pricing/index.html] or [pricing.html]. *)
