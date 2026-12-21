(** Pages verified (6.1): each page's shipped bytes read as a browser reads them (the oracle),
    styled by Blitz at every viewport, and checked by the rule catalogue. A page's result is kept in
    memory between compiles of one process, under a key of everything it was computed from; what its
    checks read that is not named by its content is recorded and compared before it is reused. *)

type dep

type t = {
  bytes : string;  (** What ships: compact, or plain when compaction would change the page. *)
  repairs : Lfm_base.Diagnostic.t list;  (** [html.syntax]: markup the browser repairs. *)
  compaction : Lfm_base.Diagnostic.t list;
  findings : Lfm_base.Diagnostic.t list;  (** The page's rules. *)
  summary : Lfm_check.Site.summary;  (** What the site rules need of it. *)
  style_error : Lfm_base.Diagnostic.t list;
  reads : string list;  (** The local URLs requested by scripts. *)
  deps : dep list;  (** What scripts and checks read that the page bytes do not already pin. *)
  hinted : int;  (** Images given loading hints ({!Hints}), written into [bytes]. *)
  sized : int;  (** Images given their width and height ({!Sizes}), written into [bytes]. *)
  critical : bool;
      (** Its blocking stylesheets split for the first screen ({!Critical_css}), in [bytes]. *)
}

type page = {
  path : string;  (** Page path in discovery. *)
  file : string;  (** The template findings point at. *)
  url : string option;  (** Where it is served; the style engine resolves against it. *)
  tree : Lfm_html.Html.node list;  (** What the rules check. *)
  bytes : string;  (** What ships: the tree compacted. *)
  inputs : string * Lfm_check.Page.concept option;
      (** Everything else its checks are computed from (its config, its concept). *)
}

val pages :
  ?prior:Lfm_base.Diagnostic.t list list ->
  ?schedule:Schedule.t ->
  ?cache:Cache_dir.t ->
  ?par:Lfm_par.t ->
  ?interact:(string -> bool) ->
  served:Served.t ->
  page:
    (Oracle.read ->
    Lfm_native.Style.doc option ->
    asset:(string -> string option) ->
    shipped:(string -> Lfm_check.Page.shipped option) ->
    made:(string -> Lfm_native.Provenance.t) ->
    Lfm_check.Page.t) ->
  page list ->
  (page * t) list * int * Lfm_base.Diagnostic.t list
(** [prior] supplies findings already available when the live verification queue is known. Every
    page, in order, with its result; how many were verified now (the rest answered from memory); and
    engine failures no page owns. [page] makes a page for the catalogue. With [cache], a page this
    process has not verified is answered from the folder when a compile before left its result there
    and nothing it read changed, and every page verified now is left there for the next. *)
