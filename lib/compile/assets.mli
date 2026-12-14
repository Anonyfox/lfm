(** CSS and JS: rendered as templates, bundled by Lightning CSS and esbuild in one call each, placed
    inline or as files under [/_assets/] by the bundling mode (6.2), and linked into each page's
    tree. *)

type page_in = {
  page : Lfm_site.Discover.page;
  config_dirs : string -> string list;
      (** The folders of the config files holding this text as a value (see {!Media.page}). *)
  html : Lfm_html.Html.node list;
  value : Lfm_tmpl.Value.t;  (** The page's [page]. *)
  used : string list;  (** The components it actually rendered. *)
}

type result = {
  pages : (string * Lfm_html.Html.node list) list;
      (** Page path to its tree, with its CSS, JS and files placed. *)
  files : Output.t list;  (** What ships under [_assets/]. *)
  shipped : (string * Lfm_check.Page.shipped) list;
  made : (string * Lfm_native.Provenance.t) list;
      (** Where each image says it comes from, by its path in the output or its [data:] URL. *)
      (** Each image file placed: its size and pixels, by its path in the output. *)
  previews : (string * string) list;  (** {!Media.result.previews}. *)
  findings : Lfm_base.Diagnostic.t list;
  images : Media.stats;
}

val assemble :
  ?par:Lfm_par.t ->
  mode:Bundling.mode ->
  root:string option ->
  outdir:string ->
  base:Lfm_site.Url.base option ->
  site:Lfm_tmpl.Value.t ->
  site_shape:Lfm_tmpl.Check.shape ->
  read:(string -> unit) ->
  page_in list ->
  result
(** [root] is the site's root ([None] for a standalone page); [base] the site's URL, whose path the
    assets live under ([/docs/_assets/]). [read] is told every config field the CSS and JS templates
    read. *)

val safe_inline : tag:string -> string -> string
(** Code as the body of a [<style>] or [<script>]: nothing in it closes or confuses the element. *)
