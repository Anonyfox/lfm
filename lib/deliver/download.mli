(** The unlisted page buyers land on after paying (design 6.6): each file with its size and a line
    on how to use it, [noindex] and sending no referrer, so its address does not travel. Plain,
    accessible, in the buyer's language. *)

type file = { name : string; label : string; note : string; size : int }

type t = {
  lang : string;
  heading : string;  (** The page's title: [Download: <name>]. *)
  title : string;  (** The product's name, its h1. *)
  subtitle : string;  (** [""] for none: the version. *)
  thanks : string;
  files : file list;
  keep : string;
}

val html : t -> string

val size : int -> string
(** [512 KB], [1.4 MB]. *)
