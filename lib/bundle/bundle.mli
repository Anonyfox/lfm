(** A bundle (rewrite/bundle.md 3): two or more deliverables of a page, or of other pages of the
    site, sold together under one name. Its goods are its units' goods, each under the unit's name,
    placed as every product's are (an unlisted download page, a freebie's page); in shops, one
    package with every unit's files, a ZIP per unit once Etsy's five files do not hold them, every
    unit's facts, and listing images that show the covers together first. *)

val folder : string
(** [deliverables/bundle]: its listing.md, when it sells in shops. *)

val assemble :
  all:(unit -> Lfm_deliver.Product.t list) ->
  local:(string -> Lfm_deliver.Product.t option) ->
  find:(string -> string -> Lfm_deliver.Product.t option) ->
  id:string ->
  Lfm_deliver.Context.t ->
  Lfm_deliver.Product.t * Lfm_deliver.Product.t list
(** Resolve units on demand. Only an implicit bundle needs all local products. *)

val product :
  own:Lfm_deliver.Product.t list ->
  find:(string -> string -> Lfm_deliver.Product.t option) ->
  id:string ->
  Lfm_deliver.Context.t ->
  Lfm_deliver.Product.t * Lfm_deliver.Product.t list
(** The bundle [deliverables.<id>] of the page, and the units it holds: the page's own products
    [own] it names by id (all of them, without [units]), and for a unit of another page
    [find page id]. *)

val all :
  own:Lfm_deliver.Product.t list ->
  find:(string -> string -> Lfm_deliver.Product.t option) ->
  Lfm_deliver.Context.t ->
  Lfm_deliver.Product.t list * Lfm_base.Diagnostic.t list
(** Every bundle of the page ([bundle], [bundle-<name>]), and what is wrong with a deliverable sold
    only in a bundle that none holds. *)
