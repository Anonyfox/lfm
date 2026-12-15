(** The image engines: probe and encode (native/rust/src/image.rs). *)

type format = Jpeg | Png | Webp | Gif | Svg

val encoder : unit -> string
(** The encoder's identity (the native archive's key): it changes whenever the encoders could
    produce other bytes for the same input. *)

val format_name : format -> string
(** ["jpeg"], ["png"], …: the names the probe answers with. *)

val format_of_name : string -> format option

type info = {
  format : format;
  width : int;
  height : int;
  animated : bool;
  cmyk : bool;
  provenance : Provenance.t;
}
(** [width] and [height] as displayed: after EXIF orientation. [cmyk]: a CMYK JPEG, whose colours
    are converted to RGB approximately. [provenance]: where its metadata says it comes from. *)

val svg_links : string -> string list
(** The external hrefs requested by the SVG decoder, without loading their targets. *)

val probe : ('k * string) list -> (('k * (info, string) Stdlib.result) list, string) Stdlib.result
(** Formats and sizes, from the headers of raster files (an SVG is parsed whole), and each JPEG's,
    PNG's and WebP's provenance from its metadata segments ({!Provenance}; nothing decoded): each
    file, under the caller's tag, with its answer; in parallel. *)

type kind = Webp | Jpeg | Png | Ico

type fit =
  | Scale  (** To [width], never wider than a raster source; the height follows. *)
  | Cover  (** Cropped from the centre to fill [width]×[height]. *)
  | Pad of float  (** Fitted into that share of the box, centred. *)

type out = {
  path : string;
  kind : kind;
  width : int;
  height : int;
  fit : fit;
  quality : float;
  background : (int * int * int * int) option;
}

val out :
  ?height:int ->
  ?fit:fit ->
  ?quality:float ->
  ?background:int * int * int * int ->
  kind:kind ->
  width:int ->
  string ->
  out
(** A variant written to the path, WebP q78 by default. *)

type images = { base : string; root : string }
(** Where an SVG source's [<image href>] files are read: relative to [base], never outside [root].
*)

type 'o job = { src : string; outs : ('o * out) list; fonts : string list; images : images option }
(** Each output under the caller's tag. [fonts]: font files for the text of an SVG source; [images]:
    where its image files may be read ([None]: none; [data:] URLs always work). *)

type failure =
  | Bad_image of string  (** The image could not be made: the source's fault. *)
  | Not_written of string  (** It was made but could not be written: the disk's fault. *)

val encode :
  emit:(string -> string -> 'a) ->
  'o job list ->
  ( ('o job * (('o * ('a, failure) Stdlib.result) list, string) Stdlib.result) list,
    string )
  Stdlib.result
(** Each source decoded once (orientation applied, colour converted to sRGB, metadata dropped),
    every variant returned to [emit] with its destination label, all jobs in parallel. One answer
    per job, in order; a job's own error means its source could not be read or decoded. *)
