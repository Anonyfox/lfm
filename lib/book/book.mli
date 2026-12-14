(** A book folder read whole (rewrite/book.md): the plan, the written chapters and the ledger,
    checked together, and the context packet for the next chapter. *)

val folder : string
(** [deliverables/book], relative to the page. *)

val max_front_note : int
(** Words a part of the front matter may run before [book.matter] warns. *)

type state = {
  dir : string;  (** The book folder. *)
  plan : Plan.t option;  (** None without a concept. *)
  findings : Lfm_base.Diagnostic.t list;
  next : Plan.row option;  (** The first planned chapter. *)
  written : int;
  complete : bool;  (** Every row is written. *)
  measures : (int * Lfm_lang.Reader.measure list) list;
  files : (string * string) list;
      (** Its distribution, by path, when the book has no errors: the EPUB of the written chapters
          (a preview until every chapter is written); once complete with a listing.md, the store
          packages (README.md, stores/<key>.md) beside it. *)
}

val check :
  ?par:Lfm_par.t ->
  ?known:(Lfm_research.Research.Id.t -> bool) ->
  ?copy:Lfm_check.Page.copy ->
  ?author:string ->
  ?publisher:string ->
  ?stores:string list ->
  lang:string ->
  dir:string ->
  shown:string ->
  unit ->
  state
(** [dir] is the book folder on disk; findings name files as [shown]/<file>. [author] (else the
    concept's Author) and [publisher] go into the EPUB; [stores] limits the store guides to those
    channels. [copy]: the project's copy policy, which the listing is judged with. *)

val packet : lang:string -> dir:string -> ?row:int -> unit -> (string, string) result
(** The context packet for the next chapter (or chapter [row]): everything the writer needs, in the
    order recall favours (rewrite/book.md §6), as Markdown. *)

val show : dir:string -> string -> (string, string) result
(** What the plan and the ledger hold on one name ([lfm book next --show]): its cast and canon
    entries and every ledger row that mentions it, as Markdown; [Error] when none does. *)

val product : ?par:Lfm_par.t -> ?id:string -> Lfm_deliver.Context.t -> Lfm_deliver.Product.t option
(** What compile ships and reports for a page with a book: checked ({!check}) in the page's language
    with its [deliverables.book] settings; sold in stores, so it needs no page. *)
