(** Font containers read by their bytes (WOFF2, WOFF, TrueType, OpenType, collections): which format
    a file is, and whether its tables stay inside it. A bounded screen of headers and directories,
    never a decoder: nothing is decompressed, and no work follows a size the file declares. *)

type kind = Woff2 | Woff | Truetype | Opentype | Collection

val kind : string -> kind option
(** From the first four bytes. *)

val name : kind -> string
(** [woff2], [woff], [truetype], [opentype], [collection]. *)

type info = {
  kind : kind option;
  sfnt_bytes : int;  (** The uncompressed size a WOFF or WOFF2 declares; [0] otherwise. *)
  issue : string option;  (** Why browsers may refuse it. *)
  unread : string option;  (** What the screen left unread. *)
}

val inspect : string -> info
