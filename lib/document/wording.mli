(** What lfm writes around a set of documents, in the buyer's language (rewrite/document.md 8): the
    start guide, the ZIP's folders, the download page, the listing images and the shop facts.
    English, German, French and Spanish; any other language falls back to English. English and
    German are Go lfm's, word for word. Every line passes lfm's copy rules and [deliver.meta] (a
    test). *)

type t = {
  guide_title : string;  (** The start guide's kicker and its file name in the ZIP. *)
  pdf_folder : string;  (** The ZIP's folder of prints. *)
  fonts_folder : string;  (** The ZIP's folder of faces and licences. *)
  documents : string;
  open_ : string;
  word : string;
  docs : string;  (** Google Docs without a copy link: upload the .docx. *)
  docs_copy : string;  (** Google Docs with a copy link. *)
  docs_link : string;  (** The copy button: ["Make my Google Docs copy"]. *)
  pages : string;
  libreoffice : string;
  fill_title : string;
  fill : string;
  fill_done : string;
  restyle : string;
  rows : string;
  print : string;
  print_paper : string;  (** [{}]: the paper's label. *)
  licence_title : string;
  licence : string;
  version : string;
  fonts : string;  (** In a file's note: [.docx, PDF, Fonts]. *)
  included : string;  (** [{} documents] *)
  included_one : string;  (** [1 document] *)
  works_with : string;
  editions : string;  (** [Editions: {}] *)
  fonts_included : string;
  paper : string;  (** [{} paper] *)
  zip : string;  (** [one ZIP per edition] *)
  heading : string;  (** The download page's title: [Download: {}]. *)
  thanks : string;  (** The download page's first line. *)
  thanks_links : string;  (** Its first line when copy links stand above the files. *)
  link_note : string;  (** Under a copy link on the download page. *)
  keep : string;  (** The download page's last line. *)
  download : string;  (** The download page's name when the product has none. *)
}

val for_lang : string -> t
(** By the language's first subtag; English for any language without its own wording. *)

val languages : string list
(** The languages with their own wording. *)

val fill : string -> string -> string
(** [fill template x]: the template with [{}] replaced by [x]. *)

val count : t -> int -> string
(** [3 documents], [1 document]. *)

val prose : t -> string list
(** Every sentence buyers read, for the copy rules. *)
