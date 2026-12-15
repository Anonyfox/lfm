(** Stage 5 of a media run: every reference placed inline (a data: URL) or as a content-hashed file
    under [/_assets/] by the bundling mode (6.2), each page rewritten in parallel: [srcset] for its
    variants, [og:image] sizes, the icon links it lacks. *)

type t = {
  findings : Lfm_base.Diagnostic.t list;
  pages : (string * Lfm_html.Html.node list) list;
  css : (string * string) list;  (** Each CSS [url()] placeholder and the URL that replaces it. *)
  files : Output.t list;  (** What ships under [_assets/], and [favicon.ico]. *)
  shipped : (string * Lfm_check.Page.shipped) list;
      (** Each image file placed, by its path in the output: its size and pixels. *)
  made : (string * Lfm_native.Provenance.t) list;
      (** What each placed image's source says it is, by its path in the output, or by the [data:]
          URL it is inlined as. *)
  previews : (string * string) list;
      (** Each raster variant placed, by its path in the output: the file on disk of its source's
          smallest variant, which the style engine decodes once to paint it. *)
}

val run :
  ?par:Lfm_par.t ->
  Media_state.t ->
  Media_resolve.t ->
  Media_plan.t ->
  mode:Bundling.mode ->
  site:Lfm_site.Url.base option ->
  Media_state.page list ->
  t
(** Rewrite each page from the plan and combine the files, previews and findings it contributes. *)
