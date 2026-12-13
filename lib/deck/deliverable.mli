(** A set of slide decks, checked and built in memory (rewrite/deck.md): lfm.json's
    [deliverables.deck], the concept, the fonts, every language's decks read and checked; then, when
    they parse and the Look's faces are present, every deck laid out once ({!Fit}: its overflows
    become [deck.design] warnings, its geometry places the .pptx's shapes), written as a .pptx
    ({!Pptx}, its package checked under [deck.package]) and printed ({!Prints}: slides, notes per
    paper, quiz sheet per paper; their inspection under [deck.layout]); each language's start guide
    ({!Start}) and ZIP ({!Sell}); and the download page, or the shop packages with their listing
    images ({!Pictures}). An edition is a language; its papers set the notes and quiz prints and the
    .pptx's notes page (the first). What compile calls for every page that has a [deliverables/deck]
    folder. *)

type input = Lfm_deliver.Context.input

type file = {
  name : string;  (** [<Title>.pptx] *)
  lang : string;
  deck : Source.t;
  pptx : string;
  prints : Prints.t;
}

type t = {
  name : string;  (** The concept's product name; [""] without one. *)
  plan : Plan.t option;
  buildable : bool;
  langs : string list;  (** Every language, sorted: one ZIP each. *)
  papers : (string * Lfm_office.Paper.t list) list;  (** Each language's papers. *)
  decks : int;  (** Decks of the first language. *)
  slides : int;  (** Their slides. *)
  minutes : int;  (** Their planned minutes. *)
  quizzes : int;  (** Their slides that ask a question. *)
  linked : int;  (** Google Slides masters linked. *)
  files : file list;
  listing : Lfm_deliver.Shop_listing.t option;  (** listing.md, in the product's own language. *)
  previews : (string * string) list;
      (** Every deck of every language as lfm dev shows it ([en/briefing.html]); never published. *)
  zips : Sell.download list;
  path : string option;  (** The download folder, when it sells on its page. *)
  settings : Lfm_deliver.Settings.t;
  goods : Lfm_deliver.Goods.t option;  (** What a buyer downloads, once built. *)
  distribution : (string * string) list;  (** Paths inside its distribution folder. *)
  findings : Lfm_base.Diagnostic.t list;
}

val folder : string
(** [deliverables/deck] *)

val make : ?par:Lfm_par.t -> input -> t
(** The decks written and printed on [par]'s domains; an unchanged set answers from memory. *)

val product : ?par:Lfm_par.t -> ?id:string -> Lfm_deliver.Context.t -> Lfm_deliver.Product.t option
(** What compile ships and reports for a page with a [deliverables/deck] folder. *)
