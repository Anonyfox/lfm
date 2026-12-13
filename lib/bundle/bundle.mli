(** A bundle (rewrite/bundle.md 3): two or more deliverables of a page, or of other pages of the
    site, sold together under one name. Its goods are its units' goods, each under the unit's name,
    placed as every product's are (an unlisted download page, a freebie's page); in shops, one
    package with every unit's files, a ZIP per unit once Etsy's five files do not hold them, every
    unit's facts, and listing images that show the covers together first. *)

val folder : string
(** [deliverables/bundle]: its listing.md, when it sells in shops. *)

val kinds : string list
(** The kinds a bundle holds, in the order it lists them when it names none. *)

val product :
  own:Lfm_deliver.Product.t list ->
  find:(string -> string -> Lfm_deliver.Product.t option) ->
  Lfm_deliver.Context.t ->
  Lfm_deliver.Product.t option * Lfm_base.Diagnostic.t list
(** The page's bundle from its own products [own] and, for a unit of another page, [find page kind];
    [None] without [deliverables.bundle], with what is wrong with a deliverable sold only in a
    bundle that does not exist. *)
