(** The start guide (rewrite/spreadsheet.md 7): [<slug>-<edition>-start.pdf], one or two pages a
    buyer opens first. The Google Sheets copy button and its address, the filled example's link,
    then the guide sheet's own steps (so the PDF and the workbook say the same), what the buyer
    needs, that downloads open in a browser and setup happens on a computer, what Excel, LibreOffice
    and Numbers do, the licence, and the seller and version. Printed by lfm's own PDF path (Blitz
    lays it out, Krilla writes it); the copy button is a link the buyer taps. Factual and about this
    file only: Etsy bans AI-written "functional guides", and this is the file's own setup sheet. *)

type guide = {
  file : string;  (** [<slug>-<edition>-start.pdf], the slug from the edition's own {!product}. *)
  edition : Workbook.edition;
  html : string;  (** What was printed. *)
  pdf : string;
  pages : int;
}

type input = {
  name : string;  (** The product's name, when the guide sheet has no title. *)
  seller : string;  (** [""] for none. *)
  version : string;  (** [""] for none. *)
  sheets : (string * string) list;  (** [deliverables.spreadsheet.sheets]: key to address. *)
  palette : Xlsx.palette;
}

val file_name : slug:string -> Workbook.edition -> string

val product : name:string -> Layout.t -> string
(** An edition's product name in its language: its guide sheet's title, else [name] (the concept's
    name), else ["Spreadsheet"]. What the start guide, the files and the first listing image call
    it. *)

val title : input -> Layout.t -> string
(** {!product} with the input's name. *)

val slug : name:string -> Layout.t -> string
(** {!product} as a file name: what the edition's files are called before [-<edition>]. *)

val html : input -> Layout.t -> string
(** The guide of an edition as the HTML that is printed. *)

val blocks : input -> Layout.t -> (string * [ `Guide of int | `Lfm ]) list
(** The guide's prose blocks, each with where it comes from: a line of the guide sheet (its index in
    the sheet's [lines]) or lfm's own wording; what the copy rules read. *)

val print : ?par:Lfm_par.t -> dir:string -> input -> Layout.t list -> (guide list, string) result
(** Every edition's guide printed; [dir] is the folder the document may read files from. *)

val prose :
  locate:(string -> Lfm_base.Diagnostic.location) ->
  Workbook.t ->
  input ->
  Layout.t list ->
  Lfm_deliver.Prose.t list
(** Every edition's guide sheet lines in its language, each at its JSON path ([locate]), each once
    per language: what the copy rules read of the guide, handed over with the goods
    ({!Lfm_deliver.Goods.t}'s [prose]). Only the agent's lines: lfm's own wording around them is
    fixed, held clean by a test, and judged together with the lines it would decide copy.machine's
    verdict on text the agent cannot change. *)
