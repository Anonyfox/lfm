(** A spreadsheet, checked and built in memory (Go's Check and Build): the concept, workbook.json
    read and validated, every edition laid out and computed blank and with every dataset, the Google
    Sheets links, the listing; then, when every formula computes, the .xlsx files per edition (blank
    and example), each re-read by the package checks, the use checks tried on the first edition, and
    the [verify] seam run over the written files. What compile calls for each page that has a
    [deliverables/spreadsheet] folder.

    Next slice (rewrite/spreadsheet.md 7): the start guide PDF, the preview, listing images, the
    download page with the copy links first and the store packages take {!t.files} and {!t.fills} as
    they are; today the files go to the download folder with the shared download page, or to the
    distribution as they are. *)

type input = {
  dir : string;  (** The deliverables/spreadsheet folder, as findings name it. *)
  config : Lfm_site.Config.t option;  (** [deliverables.spreadsheet] *)
  config_file : string;  (** The lfm.json findings point at when the config is absent. *)
  offers : string list;  (** The names in [offers]. *)
  offer : (int * string) option;  (** The price of the offer it names. *)
  taken : string -> bool;  (** A first path segment the site already uses. *)
  today : int;  (** Today's serial, for workbooks without [today]. *)
  lang : string;  (** The page's language, for the download page. *)
}

type file = {
  name : string;  (** [<slug>-<edition>.xlsx], [<slug>-<edition>-example.xlsx] *)
  edition : Workbook.edition;
  dataset : string;
  bytes : string;
  written : Xlsx.t;
}

type t = {
  name : string;  (** The concept's product name; [""] without one. *)
  plan : Plan.t option;
  workbook : Workbook.t option;
  fills : (string * (string * Fill.t) list) list;  (** Edition key to dataset to its book. *)
  buildable : bool;
  files : file list;
  formulas : int;  (** Formula cells per edition. *)
  linked : int;  (** Google Sheets masters linked. *)
  listing : Lfm_deliver.Shop_listing.t option;
  path : string option;  (** The download folder, when it sells on its page. *)
  output : (string * string) list;  (** Paths inside the output and their bytes. *)
  distribution : (string * string) list;  (** Paths inside its distribution folder. *)
  findings : Lfm_base.Diagnostic.t list;
}

val folder : string
(** [deliverables/spreadsheet] *)

val file : string
(** [workbook.json] *)

val make :
  ?par:Lfm_par.t ->
  ?verify:(today:int -> Verify.file list -> Lfm_base.Diagnostic.t list) ->
  input ->
  t
(** Editions, and then the files, on [par]'s domains. [verify] (default {!native}) checks the
    written files; an unchanged spreadsheet answers from memory. *)

val native :
  ?par:Lfm_par.t -> file:string -> today:int -> Verify.file list -> Lfm_base.Diagnostic.t list
(** Formualizer's second opinion under [spreadsheet.compat] and the schemas under
    [spreadsheet.package], at [file], side by side on [par]. *)

val slug : string -> string
(** The product's name as a file name, ["spreadsheet"] without one. *)

val copy_link : string -> string option
(** A Google Sheets address as the link that makes the buyer a copy ([…/copy]). *)
