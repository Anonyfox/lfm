(** The page buyers and readers download from (design 6.6, rewrite/bundle.md): the links to follow
    first (a spreadsheet's copy links), then each file with its size and a line on how to use it, in
    sections for a bundle's units. A paid product's page is unlisted: [noindex], sending no
    referrer, so its address does not travel. A freebie's is public: indexed, canonical, described
    for search and shares, with a link back to the page that sells. Plain, accessible, in the
    reader's language. *)

type file = { name : string; label : string; note : string; size : int }

type link = { label : string; url : string; note : string }
(** A link buyers follow instead of downloading: a Google Sheets copy link. *)

type section = { heading : string; links : link list; files : file list }
(** One product's links and files; [heading] [""] for a page of one product. *)

type public = {
  canonical : string option;  (** Its absolute address, when the site has a [url]. *)
  description : string;
  json_ld : Lfm_base.Json.t;
  meta : (string * string) list;  (** Further [<meta name content>]. *)
  back : (string * string) option;  (** The link to the page that sells: its text and address. *)
}

type t = {
  lang : string;
  heading : string;  (** The page's title. *)
  title : string;  (** The product's name, its h1. *)
  subtitle : string;  (** [""] for none: the version, the authors. *)
  about : string list;  (** Paragraphs after it: a paper's abstract. *)
  thanks : string;  (** [""] for none. *)
  sections : section list;
  keep : string;  (** [""] for none. *)
  public : public option;  (** [None]: unlisted. *)
}

val nodes : t -> Html.node list
(** The page as a tree, for the site's link graph. *)

val html : t -> string

val size : int -> string
(** [512 KB], [1.4 MB]. *)
