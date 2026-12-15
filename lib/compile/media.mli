(** Files the pages reference (5.4, 6.2): resolved from the file each reference is written in,
    checked against the site's boundary, images probed and encoded once each into the [.lfm/] cache,
    and every reference placed inline or as a content-hashed file under [/_assets/]. *)

type page = Media_state.page = {
  path : string;
  dir : string;
  html : Lfm_html.Html.node list;
  config_dirs : string -> string list;
      (** The folders of the config files that hold this text as a value, for this page: a path from
          config resolves from its config file's folder (5.4). *)
}

type stats = {
  cache : string;  (** The image cache folder. *)
  used : string list;  (** The cache entries this build used, for [sweep]. *)
  encoded : int;  (** Variants encoded now; the rest came from the cache. *)
  seconds : float;  (** Time spent encoding. *)
  read : int;  (** Files probed or hashed now; on an unchanged site the index answers for all. *)
}

type result = {
  pages : (string * Lfm_html.Html.node list) list;
      (** Each page's tree with its references placed and its origin marks removed. *)
  css : (string * string) list;  (** Each CSS [url()] placeholder and the URL that replaces it. *)
  files : Output.t list;  (** What ships under [_assets/], and [favicon.ico]. *)
  shipped : (string * Lfm_check.Page.shipped) list;
      (** Each image file placed, by its path in the output: its size and pixels. *)
  made : (string * Lfm_native.Provenance.t) list;
      (** Image provenance by output path or inline data URL. *)
  previews : (string * string) list;
      (** Each raster variant placed, by its path in the output: the file on disk of its source's
          smallest variant, which the style engine decodes once to paint it. *)
  findings : Lfm_base.Diagnostic.t list;
  stats : stats;
}

val run :
  ?par:Lfm_par.t ->
  ?now:float ->
  ?model:Lfm_tmpl.Value.t ->
  ?note:(string -> unit) ->
  mode:Bundling.mode ->
  root:string ->
  outdir:string ->
  site:Lfm_site.Url.base option ->
  comp_dir:(string -> string) ->
  render_svg:
    (note:(string -> unit) ->
    owner:string option ->
    file:string ->
    (string, Lfm_base.Diagnostic.t list) Stdlib.result) ->
  page list ->
  Lfm_native.Css.url list ->
  result
(** [site] is the site's base URL (["https://example.com/docs"]), if it has one: share images get
    absolute URLs from it. [root] is the boundary every reference stays inside and the home of
    [.lfm/]: the site's root, or a standalone page's folder. [comp_dir] gives a component's folder
    by name. [render_svg] renders an SVG template for a page ([owner] is its path) or for the site
    alone ([None]). Per-page work runs on [par]. [now] is when the image index is saved
    ({!Lfm_base.Fs.settled}); tests pass a later time. *)

val sweep : cache:string -> used:string list -> unit
(** Delete every cache entry not in [used]: after a full build, the cache holds only this site's
    images (6.3). *)
