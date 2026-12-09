(** [lfm tools critical] (rewrite/tools.md): the rules a page's first screen needs at phone, tablet
    and desktop width, matched by Stylo, and verified by laying the page out again with only those
    rules. The CSS, or with [inline_out] the page itself: changed only where its head links the
    stylesheets it splits, every other byte as written. *)

val run :
  par:Lfm_par.t ->
  ?origin:string ->
  ?base:string ->
  ?css:string list ->
  ?inline_out:bool ->
  ?out:string ->
  string ->
  Tool.t
(** [css]: stylesheets (files or URLs) the page uses but does not link; they are linked at the end
    of its head, a file by its path from the page's folder. One page's result goes to stdout or the
    [out] file; several pages' into the [out] folder by their paths. *)

val inline : base:Lfm_base.Href.t -> sheets:string list -> string -> string -> string * int
(** [inline ~base ~sheets css html]: the page with [css] in a [<style>] before the first of
    [sheets], each of them loaded without blocking and kept in [<noscript>]; every other byte as
    written. Also how many links it rewrote. *)

val head_links : string -> (int * int * (string * string option) list) list
(** Each [<link>] start tag of the head: its byte span and attributes, outside comments, scripts,
    styles, noscript and templates. *)
