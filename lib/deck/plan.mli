(** deliverables/deck/concept.md (rewrite/deck.md 3): the buyer, the promise, the decks and their
    jobs, the Look.

    {v
    # Decks: <product name>
    ## Buyer      who presents these, and a "Not for:" line
    ## Promise
    ## Decks      | Deck | Job | Languages |, one row per deck file name;
                  Languages (optional) lists the languages a deck is in when not all
    ## Look       Text font:, Heading font:, Accent:, Tables:, Headings:, Heading color:,
                  Text size:, Heading scale:
    ## Changelog  (optional)
    v} *)

type planned = Lfm_office.Plan.planned = {
  key : string;
  job : string;
  langs : string list;  (** The languages it is written in; [[]] for all. *)
  line : int;
}

type t = Lfm_office.Plan.t = {
  name : string;
  buyer : string;
  promise : string;
  planned : planned list;
  look : Lfm_office.Theme.look;
  look_line : int;  (** The Look heading's line; 1 when absent. *)
}

val file : string
(** [concept.md] *)

val kind : Lfm_office.Plan.kind

val read : string -> t * (int * string * string) list
(** The plan and its problems, each (line, message, fix): the format, the Buyer's "Not for:", the
    Decks table, the Look's lines, and Look lines a deck does not use (Paragraphs:, Line height:,
    Ornament:). *)
