(** The pictures documents place (rewrite/document.md 3.2): PNG and JPEG from
    deliverables/document/images, referenced as [images/<name>]. *)

type picture = {
  src : string;
  bytes : string;
  ext : string;  (** [png] or [jpg] *)
  px : int;
  py : int;
}

val load :
  dir:string ->
  Source.t list ->
  (string, picture) Hashtbl.t * (Source.t * int * string * string) list
(** Every picture the documents name, read and probed once by [src]; and each problem with the
    document it is in, the block's line, the message and the fix: a source outside images/, a file
    that is missing, not PNG or JPEG. *)

val size_mm : Lfm_lang.Markdown.size -> picture -> width:float -> float * float
(** The printed width and height in mm in a container [width] mm wide: 150 dpi by default, the given
    millimetres, or the share of the container; never wider than it. *)
