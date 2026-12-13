(** The words every deliverable's download and start guide share, in each language lfm writes them
    in (English, German, French, Spanish; English for any other): written once, so no two products
    say the same thing differently. A kind's own words stay in its Wording. *)

type t = {
  heading : string;  (** The download page's title: [Download: {}] with the product's name. *)
  keep : string;  (** Why to keep the download page. *)
  version : string;  (** The word before a version number. *)
  licence_title : string;  (** The licence's heading. *)
  start_title : string;  (** The start guide's title and file name: [Start here]. *)
  pdf_folder : string;  (** The folder of PDFs in a download. *)
  fonts_folder : string;  (** The folder of fonts in a download. *)
  fonts_included : string;  (** The line that says the fonts come along. *)
  works_with : string;  (** Before the apps a product works with. *)
  download : string;  (** The download's own name. *)
  thanks : string;  (** The paid download page's thanks. *)
  more : string;  (** A freebie's link back: [More from {}] with the page's name. *)
  epub_note : string;  (** Under an EPUB download. *)
  pdf_note : string;  (** Under a book's screen PDF. *)
  chapters : string;  (** After a count of chapters. *)
  kinds : (string * string) list;  (** What each kind of product is called, as a heading. *)
}

val for_lang : string -> t
(** By the tag's primary language; English for a language lfm has no words in. *)

val en : t
val de : t
val fr : t
val es : t

val fill : string -> string -> string
(** [fill template value]: the first [{}] in [template] replaced by [value]; fill again for the
    next. *)
