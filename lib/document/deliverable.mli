(** A set of editable documents, checked and built in memory (rewrite/document.md): lfm.json's
    [deliverables.document], the concept, the fonts, every language's documents read and checked;
    then, when they parse and the Look's faces are present, every document of every edition written
    as a .docx ({!Docx}), proven against the schemas ({!Package_check}) and printed ({!Print}) to
    its planned pages; each edition's start guide ({!Start}) and ZIP ({!Sell}); and the download
    page, or the shop packages with their listing images ({!Pictures}). What compile calls for every
    page that has a [deliverables/document] folder. *)

type input = {
  dir : string;  (** The deliverables/document folder, as findings name it. *)
  config : Lfm_site.Config.t option;  (** [deliverables.document] *)
  config_file : string;  (** The lfm.json findings point at when the config is absent. *)
  offers : string list;  (** The names in [offers]. *)
  offer : (int * string) option;  (** The price of the offer it names. *)
  taken : string -> bool;  (** A first path segment the site already uses. *)
  lang : string;  (** The page's language: the download page and the listing's. *)
  seller : string option;  (** [seller.name] *)
  copy : Lfm_check.Page.copy option;  (** The project's copy policy, for the listing. *)
}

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
  output : (string * string) list;  (** Paths inside the output and their bytes. *)
  distribution : (string * string) list;  (** Paths inside its distribution folder. *)
  findings : Lfm_base.Diagnostic.t list;
}

val folder : string
(** [deliverables/document] *)

val make : ?par:Lfm_par.t -> input -> t
(** The documents written and printed on [par]'s domains; an unchanged set answers from memory. *)
