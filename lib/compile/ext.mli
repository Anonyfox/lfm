(** What a file's extension says, for the files lfm ships. *)

val of_path : string -> string
(** The lowercase extension without the dot; [""] when there is none. *)

val raster : string -> bool
(** JPEG, PNG, WebP or GIF: formats lfm decodes and encodes. *)

val image : string -> bool
(** Any image format, including those shipped as they are (SVG, AVIF). *)

val svg : string -> bool

val font : string -> bool
(** TrueType or OpenType, which share cards can set text in. *)

val mime : string -> string

val stem : string -> string
(** The file name without extension as a URL-safe slug: ["Hero Photo (1).JPG"] → ["hero-photo-1"].
*)
