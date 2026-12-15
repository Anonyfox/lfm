(** Stage 1 of a media run: every page's references collected (in parallel), then each resolved once
    from the file it is written in, against the site's boundary; SVG templates rendered; each page's
    icon and the site's found. Problems are reported to the {!Media_state.t} and leave the reference
    as written. *)

type img_use = {
  page : Media_state.page;
  file : string;  (** The template the [<img>] is written in. *)
  src : string;  (** The source it resolved to. *)
  attrs : Lfm_html.Html.Attr.t;
}

type t
type collected

val collect :
  par:Lfm_par.t ->
  model:Lfm_tmpl.Value.t ->
  comp_dir:(string -> string) ->
  Media_state.page list ->
  collected list

val run :
  Media_state.t ->
  site:Lfm_site.Url.base option ->
  comp_dir:(string -> string) ->
  render_svg:
    (owner:string option -> file:string -> (string, Lfm_base.Diagnostic.t list) Stdlib.result) ->
  Media_state.page list ->
  collected list ->
  Lfm_native.Css.url list ->
  t

val lookup :
  t ->
  ?social:Media_state.page ->
  Media_state.page ->
  origin:string ->
  dir:string ->
  string ->
  (string * string, unit) Stdlib.result
(** What a reference resolved to (its source and fragment), read-only: safe from every domain. *)

val imgs : t -> img_use list
(** Every [<img>] that resolved, in page order. *)

val others : t -> (string * Refs.kind) list
(** Every other reference that resolved: its source and kind. *)

val css : t -> (Lfm_native.Css.url * (string * string) option) list
(** Each CSS [url()] with its source and fragment, when it resolved. *)

val home_first : Media_state.page list -> Media_state.page list
(** The pages, the home page first: who names the site's icon and manifest. *)

val site_icon : t -> string option

val own_icon : t -> Media_state.page -> bool
(** The page names an icon itself. *)

val icon_of : t -> Media_state.page -> string option
(** The page's icon, or the site's. *)

val dir_of : t -> Media_state.page -> string -> string
(** The folder a reference in [origin] (a component's name, or [""] for the page) resolves from. *)

val css_kind : string -> Refs.kind
(** How a stylesheet's [url()] to this file is planned: a picture for a raster image. *)
