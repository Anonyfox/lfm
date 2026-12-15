(** Assemble the products of the requested pages, following bundle references outside that scope. *)
val assemble :
  par:Lfm_par.t ->
  today:Lfm_research.Day.t ->
  root_failed:bool ->
  loaded:Lfm_site.Model.page_in list ->
  model:Lfm_site.Model.t ->
  site_shape:Lfm_tmpl.Check.shape ->
  settings:(string -> Settings.t) ->
  briefs:Brief.page list ->
  in_scope:(Lfm_site.Discover.page -> bool) ->
  comps:Lfm_tmpl.Component.t list ->
  Lfm_deliver.Product.t list * Lfm_base.Diagnostic.t list
(** Products in report order and the findings for units left unsold. *)
