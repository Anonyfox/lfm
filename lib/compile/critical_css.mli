(** Critical CSS (6.5, tier 2), an automatic repair shown in the report: a page that blocks on a
    stylesheet file gets the rules its first screen needs inline, and loads the file without
    blocking ([media="print"] switched to [all] on load, with a [noscript] fallback). The split is
    verified by laying the page out with the inline rules alone; when the first screen would change,
    the stylesheet keeps blocking and [critical.split] says what changed. Results are kept in memory
    between compiles of one process, by everything they are computed from. *)

type page = {
  file : string;  (** The template findings point at. *)
  url : string;  (** Where the page is served. *)
  tree : Lfm_html.Html.node list;  (** As it ships. *)
}

val run :
  ?par:Lfm_par.t ->
  scope:string ->
  files:Lfm_native.Style.file list ->
  page list ->
  (Lfm_html.Html.node list * bool) list * Lfm_base.Diagnostic.t list
(** Each page's tree, split where that is verified (and whether it was), in order; and the findings.
    [files] as the style engine takes them. *)

val loaded : Lfm_html.Html.node list -> Lfm_html.Html.node list
(** The tree as it is styled once its stylesheet has loaded: a link this stage wrote, or any link
    switched from [media="print"] to [all] on load, read as [media="all"]. The elements stay as they
    are, so the style model lines up with the page. *)
