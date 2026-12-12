(** The book's concept (rewrite/book.md §3): [deliverables/book/concept.md], one format for fiction
    and nonfiction, parsed with the plan checks ([book.concept], [book.plan], [book.evidence]). *)

type kind = Fiction | Nonfiction
type status = Planned | Draft | Done

type row = {
  n : int;
  title : string;
  change : string;  (** What is different at the chapter's end. *)
  resists : string;  (** What pushes back. *)
  on_stage : string list;  (** Names: cast, canon. *)
  words : int;  (** The target. *)
  file : string;  (** Relative to the book folder: chapters/01.md. *)
  status : status;
  line : int;
}

type beat = { beat : string; chapter : int; what : string }

type matter = {
  part : string;  (** Its heading: Dedication, A note on the law, About the author. *)
  front : bool;  (** Before chapter one, else after the last. *)
  mfile : string;  (** Relative to the book folder: matter/note.md. *)
  mline : int;
}

type t = {
  kind : kind;
  language : string option;  (** The book's own language, when it differs from the page's. *)
  author : string;  (** As the book names its author; an Open: line until the owner decides. *)
  trim : string;  (** The print size, from Look's Trim: line ({!Pages.trims}); 5x8in by default. *)
  narrator : string option;
      (** In a first-person book, the narrator (Change's Whose), who is "I" and never named. *)
  matter : matter list;  (** Matter's rows, in order. *)
  title : string;
  subtitle : string;
  notice : string;
      (** [Notice:] in Book: the disclaimer the subject needs (not advice, invented people), for the
          copyright page at the back; [""] for none. *)
  cast : (string * string) list;  (** Name and the rest of its line. *)
  canon : (string * string * string) list;  (** Fact, value, source. *)
  arc : beat list;
  sample : string option;  (** The voice sample's path, relative to the book folder. *)
  chapters : row list;
  sections : (string * string) list;  (** Each section's text, for the context packet. *)
  words : int;  (** The concept's own length, in words. *)
}

val file : string

val beats : string list
(** Opening, Turn, Worst, Climax, Ending: the Arc's rows, in this order. *)

val min_words : int
val max_words : int

val tolerance : float
(** A chapter lands within its target ± this share (0.25), on both sides. *)

val max_share : float
(** The concept's ceiling as a share of the book's target words (0.10). *)

val max_row_words : int

val max_notice_words : int
(** A chapter row's ceiling: Change, Resists and On stage together (60 words). *)

val parse :
  ?known:(Lfm_research.Research.Id.t -> bool) ->
  file:string ->
  string ->
  t * Lfm_base.Diagnostic.t list
(** The plan and its findings. [known] tells which research IDs exist; without it citations are not
    checked. *)

val names : t -> string list
(** Every name the plan knows: cast and canon facts. *)
