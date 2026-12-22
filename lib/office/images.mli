(** The pictures a deliverable places (spec/document.md 3.2): PNG and JPEG from its images folder,
    referenced as [images/<name>]. Documents and decks share it. *)

type picture = {
  src : string;
  bytes : string;
  ext : string;  (** [png] or [jpg] *)
  px : int;
  py : int;
}

val load :
  dir:string ->
  shown:string ->
  ('o * int * string) list ->
  (string, picture) Hashtbl.t * ('o * int * string * string) list
(** Every picture named (each with its owner, the line it is on and its source), read and probed
    once by source; and each problem with its owner and line, the message and the fix: a source
    outside images/, a file that is missing, not PNG or JPEG. [shown] is [dir] as fixes name it. *)

val link : picture -> string
(** Where a page lfm lays out loads the picture from, relative to its base. *)

val linked : (string, picture) Hashtbl.t -> (string * string) list
(** The pictures as such a page's files: each {!link} and its bytes. *)

val data_url : picture -> string
(** The picture inline, for a page that must stand alone. *)

val size_mm : Lfm_lang.Markdown.size -> picture -> width:float -> float * float
(** The printed width and height in mm in a container [width] mm wide: 150 dpi by default, the given
    millimetres, or the share of the container; never wider than it. *)
