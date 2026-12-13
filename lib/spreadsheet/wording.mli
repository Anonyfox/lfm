(** What lfm writes around a spreadsheet, in the buyer's language: the start guide, the download
    page, the listing images and the shop facts. English, German, French and Spanish; any other
    language falls back to English. Every line passes lfm's copy rules (a test). *)

type t = {
  start_title : string;  (** The start guide's kicker. *)
  copy_button : string;
  copy_example : string;
  sheets_note : string;  (** What the copy link does. *)
  no_link : string;  (** In place of the copy button while no master is linked. *)
  need_title : string;
  need_sheets : string;
  need_excel : string;
  browser : string;  (** Download in a browser, not a shop's app. *)
  computer : string;  (** Set it up on a computer. *)
  apps_title : string;
  excel : string;
  libreoffice : string;
  numbers : string;
  licence_title : string;
  licence : string;
  licence_files : string;  (** The licence while no copy link exists. *)
  version : string;
  thanks : string;  (** The download page's first line. *)
  thanks_files : string;  (** Its first line while no copy link exists. *)
  keep : string;  (** The download page's last line. *)
  blank_note : string;
  example_note : string;
  start_note : string;
  start_note_files : string;  (** The start guide's note while it holds no copy link. *)
  excel_label : string;  (** ["Excel"] *)
  example_label : string;  (** ["example"] *)
  start_label : string;  (** ["Start guide"] *)
  works_with : string;
  basic : string;  (** Numbers' support: ["basic"]. *)
  tabs : string;  (** ["{} tabs"] *)
  formulas : string;  (** ["{} formulas, each computed and checked"] *)
  editions : string;  (** ["Editions: {}"] *)
}

val for_lang : string -> t
(** By the language's first subtag; English for any language without its own wording. *)

val languages : string list
(** The languages with their own wording. *)

val fill : string -> string -> string
(** [fill template x]: the template with [{}] replaced by [x]. *)
