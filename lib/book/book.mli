(** A book folder read whole (rewrite/book.md): the plan, the written chapters and the ledger,
    checked together, and the context packet for the next chapter. *)

val folder : string
(** [deliverables/book], relative to the page. *)

type state = {
  dir : string;  (** The book folder. *)
  plan : Plan.t option;  (** None without a concept. *)
  findings : Lfm_base.Diagnostic.t list;
  next : Plan.row option;  (** The first planned chapter. *)
  written : int;
  complete : bool;  (** Every row is written. *)
  measures : (int * Lfm_lang.Reader.measure list) list;
}

val check :
  ?par:Lfm_par.t ->
  ?known:(Lfm_research.Research.Id.t -> bool) ->
  lang:string ->
  dir:string ->
  shown:string ->
  unit ->
  state
(** [dir] is the book folder on disk; findings name files as [shown]/<file>. *)

val packet : lang:string -> dir:string -> ?row:int -> unit -> (string, string) result
(** The context packet for the next chapter (or chapter [row]): everything the writer needs, in the
    order recall favours (rewrite/book.md §6), as Markdown. *)
