(** What pages load, by the absolute URL they load it at: the files that ship beside the pages, read
    once per compile. A site without a URL is served at a stand-in origin, the same for pages and
    files, so references resolve as they will on the real one. Read-only once made, so the checks
    may ask from any domain. *)

type t

val make :
  ?par:Lfm_par.t ->
  base_url:Lfm_site.Url.base option ->
  known:(string * Lfm_check.Page.shipped) list ->
  ?made:(string * Lfm_native.Provenance.t) list ->
  ?previews:(string * string) list ->
  Output.t list ->
  t
(** [known]: what the media stage knows of files it placed (sizes and a raster's pixels), by output
    path. [made]: what each image's source says it is, by output path or [data:] URL. Text and style
    files are read here, in parallel. *)

val preview : width:int -> height:int -> string -> string
(** An image as the style engine takes it: its natural size, then the bytes of a smaller rendition
    to paint it from ("LFMIMAGE", width and height as little-endian u32, the bytes). *)

val base : t -> string
(** The origin pages are checked at: the site's URL, or the stand-in. *)

val body : t -> Output.t -> string option
(** A file's bytes: those read for this compile, else read now. *)

val styles : t -> Lfm_native.Style.file list
(** What the style engine loads: stylesheets, fonts and images (a raster as its natural size and the
    bytes of its smallest rendition), and what page scripts load or fetch ({!Ext.scripted}). *)

val paths : t -> string list
(** Every URL the build serves, pages included: which files exist for a script's request. *)

val sizes : t -> (string * int) list
(** Every served URL with its size as it ships: what the metrics' requests transfer. *)

val asset : t -> string -> string option
(** The bytes at a URL the pages load; [None] for another origin's. *)

val shipped : t -> string -> Lfm_check.Page.shipped option
(** The size (and a raster's pixels) of what ships at a URL. *)

val made : t -> string -> Lfm_native.Provenance.t
(** Where the image at a URL (or a [data:] URL) says it comes from. *)
