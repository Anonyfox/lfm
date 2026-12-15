val all :
  paths:string list ->
  own:Lfm_deliver.Product.t list ->
  find:(string -> string -> Lfm_deliver.Product.t option) ->
  Lfm_deliver.Context.t ->
  Lfm_deliver.Product.t list * Lfm_base.Diagnostic.t list
(** The bundles and unsold units of one page, including its reads across pages. *)
