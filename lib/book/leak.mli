(** What a book never prints (rewrite/book.md §5.2), in every language lfm writes books in: AI,
    unless AI is the book's subject; how the book was made; hedges and liability boilerplate; that
    its people are invented; text left from drafting. All [book.meta] errors, wherever a reader or a
    buyer meets the text. *)

type kind =
  | Ai  (** names AI in a book whose subject it is not *)
  | Made  (** says how the book was made, by AI or with digital tools *)
  | Hedge  (** a disclaimer or hedge: not advice, consult a professional, at your own risk *)
  | Invented  (** says its people or events are invented *)
  | Draft  (** text left from drafting: "I hope this helps", "[insert …]", "lorem ipsum" *)

type hit = { line : int; kind : kind; sentence : string }

val scan : lang:string -> fiction:bool -> ai:bool -> hedges:bool -> string -> hit list
(** The sentences of a Markdown or HTML text that leak, with their lines, as a reader sees the text:
    emphasis, quotations, tables, image text and footnotes read, link targets, code and comments
    not. [ai]: the book is about AI, so naming it is fine. [hedges]: whether disclaimers count,
    false only for the [Notice:] that exists to hold one. *)

val names_ai : lang:string -> string -> bool
(** The text names AI: a term or tool, or the language's acronym in capitals. *)

val about_ai : lang:string -> Plan.t -> bool
(** AI is the book's subject: the Promise, a Cast line or a Canon fact names it. *)

val findings : file:string -> what:string -> hit list -> Lfm_base.Diagnostic.t list
(** [book.meta] errors for the first three hits in [file]; [what] starts the message: "The chapter",
    "The listing". *)
