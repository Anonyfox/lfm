(** A set of editable documents, checked and built in memory (rewrite/document.md): lfm.json's
    [deliverables.document], the concept, the fonts, every language's documents read and checked;
    then, when they parse and the Look's faces are present, every document of every edition written
    as a .docx ({!Docx}), proven against the schemas ({!Package_check}) and printed ({!Print}) to
    its planned pages; each edition's start guide ({!Start}) and ZIP ({!Sell}); and the download
    page, or the shop packages with their listing images ({!Pictures}). What compile calls for every
    page that has a [deliverables/document] folder. *)

type input = Lfm_deliver.Context.input

type file = {
  name : string;  (** [<Title>.docx] *)
  edition : Edition.t;
  doc : Source.t;
  docx : string;
  pdf : string;  (** Its print. *)
  pages : int;
}

type t = {
  name : string;  (** The concept's product name; [""] without one. *)
  plan : Plan.t option;
  buildable : bool;
  editions : Edition.t list;
  documents : int;  (** Documents the concept plans. *)
  fields : int;  (** Fields to fill, over every document of every language. *)
  linked : int;  (** Google Docs masters linked. *)
  files : file list;
  listing : Lfm_deliver.Shop_listing.t option;  (** listing.md, in the product's own language. *)
  previews : (string * string) list;
      (** Every document of every edition as lfm dev shows it ([en-a4/invoice.html]); never
          published. *)
  zips : Sell.download list;
  path : string option;  (** The download folder, when it sells on its page. *)
  settings : Lfm_deliver.Settings.t;
  goods : Lfm_deliver.Goods.t option;  (** What a buyer downloads, once built. *)
  distribution : (string * string) list;  (** Paths inside its distribution folder. *)
  findings : Lfm_base.Diagnostic.t list;
}

val folder : string
(** [deliverables/document] *)

val make : ?par:Lfm_par.t -> input -> t
(** The documents written and printed on [par]'s domains; an unchanged set answers from memory. *)

val product : ?par:Lfm_par.t -> ?id:string -> Lfm_deliver.Context.t -> Lfm_deliver.Product.t option
(** What compile ships and reports for a page with a [deliverables/document] folder. *)
