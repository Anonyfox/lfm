(** What a buyer never reads (rewrite/book.md §5.2), in every language lfm writes products in: AI,
    unless AI is the product's subject; how the product was made; hedges and liability boilerplate;
    that its people are invented; text left from drafting. Books, shop listings, workbooks and
    printables report each as an error, wherever a reader or a buyer meets the text. *)

type kind =
  | Ai  (** names AI in a product whose subject it is not *)
  | Made  (** says how the product was made, by AI or with digital tools *)
  | Hedge  (** a disclaimer or hedge: not advice, consult a professional, at your own risk *)
  | Invented  (** says its people are invented *)
  | Draft  (** text left from drafting: "I hope this helps", "[insert …]", "lorem ipsum" *)

type hit = { line : int; kind : kind; sentence : string }

val scan : lang:string -> fiction:bool -> ai:bool -> hedges:bool -> string -> hit list
(** The sentences of a Markdown or HTML text that leak, with their lines, as a reader sees the text:
    emphasis, quotations, tables, image text and footnotes read, link targets, code and comments
    not. [ai]: the product is about AI, so naming it is fine. [hedges]: whether disclaimers count,
    false only for a book's [Notice:] that exists to hold one. *)

val names_ai : lang:string -> string -> bool
(** The text names AI: a term or tool, or the language's acronym in capitals. *)

val message : kind -> string
(** What a hit does, after its subject: "names AI", "hedges". *)
