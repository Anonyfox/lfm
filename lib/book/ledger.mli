(** The ledger (rewrite/book.md §6): [deliverables/book/ledger.md], one row per written chapter, the
    book's memory between chapters. Checked against the chapters ([book.ledger]); read into the
    context packet. *)

type row = {
  n : int;
  summary : string;
  changed : string;  (** Facts that changed: who knows what, who is where. *)
  opened : string list;  (** Threads opened. *)
  closed : string list;  (** Threads closed. *)
  time : string;  (** Story time (fiction) or terms introduced (nonfiction). *)
  line : int;
}

type t = { rows : row list; left_open : string list  (** Threads left open on purpose. *) }

val file : string
val empty : t
val parse : file:string -> string -> t * Lfm_base.Diagnostic.t list

val check :
  file:string ->
  plan:Plan.t ->
  written:(Plan.row * string) list ->
  complete:bool ->
  t ->
  Lfm_base.Diagnostic.t list
(** Every written chapter has its row; the plan's names in a summary appear in its chapter; a closed
    thread was opened before; once [complete], every thread is closed or left open on purpose. *)

val open_threads : t -> (string * int) list
(** Threads still open, with the chapter that opened them. *)

val names : t -> string list
(** Capitalised words of the ledger's Changed column: names the book has introduced. *)
