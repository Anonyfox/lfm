(** lfm's linked engines. Only this library calls the engines' archives (section 10). Every engine
    takes all of a compile's inputs in one call. *)

val engines : unit -> (string * string) list
(** Each linked engine with its version, for [lfm version]: [native], [go], [esbuild]. *)

type problem = { message : string; file : string; line : int; column : int }
(** A problem an engine found in the author's code, at their file when it knows one ([line] 0: no
    position). *)

(** Every engine call answers [Error why] when the engine itself failed: a malformed answer, a
    panic, or a request it could not read. Problems in the author's code are part of an [Ok]. *)

module Css : sig
  type sheet = { path : string; code : string }
  (** [path] is where the source lives: [@import]s resolve from its folder. *)

  type url = { placeholder : string; url : string; file : string; line : int; column : int }
  (** A [url()] in the output code, written as [placeholder]; [url] is relative to [file], the
      stylesheet that wrote it, which may be an import. *)

  type result = { code : string; errors : problem list; warnings : problem list; urls : url list }
  (** [warnings]: invalid declarations CSS would drop silently. [urls]: every [url()], to be
      replaced by its final address. *)

  val bundle :
    minify:bool -> root:string -> ('k * sheet) list -> (('k * result) list, string) Stdlib.result
  (** Lightning CSS: [@import]s inlined, lowered for modern browsers, minified. Each sheet comes
      back with its own key, in order. An [@import] outside [root] (the site) is an error. *)
end

module Js : sig
  type loader = Js | Ts | Tsx | Jsx

  type entry = { id : string; path : string; code : string; loader : loader }
  (** [path] is the entry's real path (imports and npm packages resolve from its folder); [code] its
      rendered contents. *)

  type output = { path : string; code : string }
  (** Relative to the output folder: entries and the chunks they share. *)

  type result = {
    outputs : output list;
    entries : (string * string) list;  (** Entry id to its output path. *)
    imports : (string * string list) list;
        (** Output path to the outputs it loads, statically or through [import()]. *)
    errors : problem list;
    warnings : problem list;
  }

  val empty : result
  (** No outputs, no findings: what a build that could not run leaves. *)

  val bundle :
    minify:bool ->
    splitting:bool ->
    outdir:string ->
    root:string ->
    ?modules:entry list ->
    entry list ->
    (result, string) Stdlib.result
  (** esbuild: every page's JS in one build. With [splitting], code shared by entries becomes chunks
      emitted once. [modules] are served from memory like entries (rendered templates) but are not
      entry points. A file outside [root] (the site), followed symlinks included, is not read. *)
end

module Image : sig
  type format = Jpeg | Png | Webp | Gif | Svg

  val encoder : unit -> string
  (** The encoder's identity (the native archive's key): it changes whenever the encoders could
      produce other bytes for the same input. *)

  val format_name : format -> string
  (** ["jpeg"], ["png"], …: the names the probe answers with. *)

  val format_of_name : string -> format option

  type info = { format : format; width : int; height : int; animated : bool; cmyk : bool }
  (** [width] and [height] as displayed: after EXIF orientation. [cmyk]: a CMYK JPEG, whose colours
      are converted to RGB approximately. *)

  val probe : ('k * string) list -> (('k * (info, string) Stdlib.result) list, string) Stdlib.result
  (** Formats and sizes, from the headers of raster files (an SVG is parsed whole): each file, under
      the caller's tag, with its answer; in parallel. *)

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

  type 'o job = {
    src : string;
    outs : ('o * out) list;
    fonts : string list;
    images : images option;
  }
  (** Each output under the caller's tag. [fonts]: font files for the text of an SVG source;
      [images]: where its image files may be read ([None]: none; [data:] URLs always work). *)

  type failure =
    | Bad_image of string  (** The image could not be made: the source's fault. *)
    | Not_written of string  (** It was made but could not be written: the disk's fault. *)

  val encode :
    'o job list ->
    ( ('o job * (('o * (unit, failure) Stdlib.result) list, string) Stdlib.result) list,
      string )
    Stdlib.result
  (** Each source decoded once (orientation applied, colour converted to sRGB, metadata dropped),
      every variant written atomically, all jobs in parallel. One answer per job, in order; a job's
      own error means its source could not be read or decoded. *)
end
