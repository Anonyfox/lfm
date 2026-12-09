(** Critical CSS (6.5, tier 2), an automatic repair shown in the report: a page that blocks on a
    stylesheet file gets the rules its first screen needs inline, and loads the file without
    blocking ([media="print"] switched to [all] on load, with a [noscript] fallback). The style
    model derives the split from the layout it is made of and verifies it by laying the page out
    with the inline rules alone ({!Lfm_native.Style.critical}); when the first screen would change,
    the stylesheet keeps blocking and [critical.split] says what changed. *)

val onload : string
(** How a split stylesheet switches from [media="print"] to every medium once it has arrived. *)

val blocking :
  base:Lfm_base.Href.t -> local:(string -> bool) -> Lfm_html.Html.node list -> string list
(** The stylesheets the page blocks on: each [<link rel=stylesheet>] of its head for every medium,
    to a file the build serves ([local] holds its absolute URL), in order. *)

val rewrite :
  base:Lfm_base.Href.t ->
  sheets:string list ->
  string ->
  Lfm_html.Html.node list ->
  Lfm_html.Html.node list
(** [rewrite ~base ~sheets css tree]: the critical rules [css] inline before the first of [sheets],
    each of them loaded without blocking, and inside [noscript] as they were. *)

val align :
  base:Lfm_base.Href.t ->
  sheets:string list ->
  before:Lfm_html.Html.node list ->
  after:Lfm_html.Html.node list ->
  (int array * string array) option
(** How the elements of a page as [rewrite] left it ([after]) line up with those before ([before]),
    both as a browser builds them: each element in pre-order, with its index before or [-1] for one
    the rewrite inserted, and its name; what {!Lfm_native.Style.realign} takes. [None] when the
    trees differ in more than that. *)

val findings : file:string -> Lfm_native.Style.critical -> Lfm_base.Diagnostic.t list
(** [critical.split] when a split would change the first screen; an engine finding when it failed.
*)
