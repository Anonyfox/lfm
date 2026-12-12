(** The book's store packages (rewrite/book.md §7): every file once, a guide per channel in
    [stores/] naming the files it takes and every field to paste, and a README over them. Channels
    that refuse the book as declared (generated text) are named in the README only. The rules are
    those published in October 2026; the README asks the owner to confirm them. *)

type channel = {
  key : string;
  name : string;
  url : string;
  takes : [ `Epub | `Pdf | `Paperback ] list;
  refuses_generated : string option;
  wrap : string option;
      (** The spine formula of the one-piece paperback cover lfm lays out for it ([kdp], [lulu]);
          [None]: it takes the paperback on its own cover template. *)
  notes : string list;
}

val channels : channel list

val keys : string list
(** Every channel's key, in order. *)

val cover_file : string
(** [cover.jpg]: the store cover, which every channel takes. *)

val wrap_file : string -> string
(** [paperback-cover-<formula>.pdf] *)

val wraps : ?only:string list -> generated:bool -> unit -> string list
(** The spine formulas the chosen channels that take the book need a cover laid out with. *)

val package :
  ?only:string list ->
  title:string ->
  listing:Lfm_deliver.Shop_listing.t ->
  (string * string * string) list ->
  (string * string) list
(** [files] are (name, bytes, what it is) for the book's files; the result is every file of the
    package by its path: the files themselves, README.md and stores/<key>.md, for the channels in
    [only] when given (the owner's choice in lfm.json), else for every channel. *)
