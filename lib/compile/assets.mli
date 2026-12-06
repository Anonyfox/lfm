(** CSS and JS: rendered as templates, bundled by Lightning CSS and esbuild in one call each, placed
    inline or as files under [/_assets/] by the bundling mode (6.2), and linked into each page's
    tree. *)

type mode = Dynamic | Compact | Efficient

val mode_of : Lfm_site.Config.t option -> mode

type page_in = {
  page : Lfm_site.Discover.page;
  config_dirs : string -> string list;
      (** The folders of the config files holding this text as a value (see {!Media.page}). *)
  html : Lfm_tmpl.Html.node list;
  value : Lfm_tmpl.Value.t;  (** The page's [page]. *)
  used : string list;  (** The components it actually rendered. *)
}

type result = {
  pages : (string * Lfm_tmpl.Html.node list) list;
      (** Page path to its tree, with its CSS and JS linked. *)
  files : Output.t list;  (** Paths inside the output folder ([_assets/…]) and their bytes. *)
  findings : Lfm_base.Diagnostic.t list;
  cache : string * string list;  (** The image cache and the entries this build used. *)
  encoded : int * float;  (** Image variants encoded now, and the seconds it took. *)
}

val assemble :
  ?par:Lfm_par.t ->
  mode:mode ->
  root:string option ->
  outdir:string ->
  base_path:string ->
  site_url:string ->
  site:Lfm_tmpl.Value.t ->
  site_shape:Lfm_tmpl.Check.shape ->
  read:(string -> unit) ->
  page_in list ->
  result
(** [root] is the site's root ([None] for a standalone page); [base_path] the URL path the site is
    served under, ending in [/] (assets live at [base_path ^ "_assets/"]). [read] is told every
    config field the CSS and JS templates read. *)
