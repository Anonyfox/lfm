(** Tells of generated text: one vocabulary per language (data/tells/<lang>.txt), read by the copy
    rules (copy.filler, copy.tells, copy.vague-source), copy.machine's habit counts, papers and the
    prose of every Markdown deliverable. Entries are Rust regex alternatives, lowercase, that fold
    to ASCII ({!Fold}). *)

type t = {
  habits : string list;
      (** Words and phrases generated prose overuses: copy.machine counts them. *)
  marked : string list;  (** The habits that mark generated text by themselves. *)
  stock : string list;  (** Stock introductions and filler phrases. *)
  tells : string list;  (** Stock phrases of generated copy, wrong at the first use. *)
  repeated : string list;  (** Constructions wrong from their second use. *)
  unsourced : string list;  (** Claims of what studies or experts show. *)
  sources : string list;  (** What names a source in a sentence. *)
}

val languages : string list
(** The languages with a vocabulary, by primary subtag. *)

val find : string -> t option
(** A language's vocabulary, by its tag's primary subtag. *)

val union : (t -> string list) -> string list
(** One field of every language's vocabulary, in language order: what the copy rules match on a page
    in any language. *)

val words : string list -> string
(** The alternatives as one pattern of whole words or phrases. *)

val sources : string -> string
(** The language's source pattern, URLs and numbered references ([[3]]) included; every language's
    for an unknown one. *)

type kind =
  | Stock  (** A stock phrase or filler. *)
  | Marked  (** A word that marks generated text. *)
  | Repeated  (** A construction used twice or more. *)
  | Unsourced  (** A claim of what research shows, with no source in its sentence. *)

type hit = { text : int; kind : kind; phrase : string; count : int }
(** In text [text], [phrase] as written there; [count] uses in all texts for [Repeated], else 1. *)

val scan : ?kinds:kind list -> lang:string -> string list -> hit list
(** The tells in a deliverable's texts, in order: each phrase once, at its first use; [kinds]
    (default all) chooses which. Nothing for a language without a vocabulary. *)

val findings :
  ?kinds:kind list -> lang:string -> (int * string) list -> (int * string * string) list
(** The one check of every Markdown deliverable's prose: {!scan} over texts that carry their lines,
    as [(line, message, fix)]. *)

val claims : lang:string -> string list -> string option array
(** Each text's first claim of what research shows, as written, whatever sources it names: for
    callers whose sources are not words (a paper's citations). *)

val message : hit -> string
(** What the hit says about the text. *)

val fix : kind -> string
