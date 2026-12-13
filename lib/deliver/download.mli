(** The unlisted page buyers land on after paying (design 6.6): the links buyers follow first (a
    spreadsheet's copy links), then each file with its size and a line on how to use it, [noindex]
    and sending no referrer, so its address does not travel. Plain, accessible, in the buyer's
    language. *)

type file = { name : string; label : string; note : string; size : int }

type link = { label : string; url : string; note : string }
(** A link buyers follow instead of downloading: a Google Sheets copy link. *)

type t = {
  lang : string;
  heading : string;  (** The page's title: [Download: <name>]. *)
  title : string;  (** The product's name, its h1. *)
  subtitle : string;  (** [""] for none: the version. *)
  about : string list;  (** Paragraphs after it: a paper's authors, date and abstract. *)
  thanks : string;  (** [""] for none. *)
  links : link list;  (** Shown first, before the files. *)
  files : file list;
  keep : string;  (** [""] for none. *)
}

val html : t -> string

val size : int -> string
(** [512 KB], [1.4 MB]. *)
