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

val styling : string -> bool
(** What the style engine loads: stylesheets and web fonts. *)

val scripted : string -> bool
(** What page scripts load or fetch: scripts and their data (JSON, text, XML, CSV, a manifest). *)

val text : string -> bool
(** A text format a browser reads (HTML, scripts, CSS, JSON, SVG, XML, plain text, manifests): what
    can carry a leaked secret. *)

val mime : string -> string

val stem : string -> string
(** The file name without extension as a URL-safe slug: ["Hero Photo (1).JPG"] → ["hero-photo-1"].
*)

val suffix : string -> string
(** The extension as an asset name ends in it: [".pdf"], or [""] when there is none or it is not
    letters and digits (at most 10). *)
