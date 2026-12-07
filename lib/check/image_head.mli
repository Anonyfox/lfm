(** An image's format and pixel size from its first bytes: PNG, JPEG, GIF, WebP (lossy, lossless,
    extended), SVG by its text. Bounded reads only; nothing is decoded. *)

type format = Png | Jpeg | Gif | Webp | Svg

val name : format -> string

type t = { format : format; size : (int * int) option  (** Width and height; [None] if unread. *) }

val read : string -> t option
(** [None] when the bytes are no image this reads. *)
