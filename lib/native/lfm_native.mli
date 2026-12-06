(** lfm's linked engines. Only this library calls C (section 10). Every engine takes all of a
    compile's inputs in one call. *)

val engines : unit -> (string * string) list
(** Each linked archive with its version, for [lfm version]. *)

type problem = { message : string; file : string; line : int; column : int }
(** A problem an engine found, at the author's file when it knows one. *)

module Css : sig
  type sheet = { id : string; path : string; code : string }
  (** [path] is where the source lives: [@import]s resolve from its folder. *)

  type url = { placeholder : string; url : string; file : string; line : int; column : int }
  (** A [url()] in the output code, written as [placeholder]; [url] is relative to [file], the
      stylesheet that wrote it, which may be an import. *)

  type result = {
    id : string;
    code : string;
    errors : problem list;
    warnings : problem list;
    imports : string list;
    urls : url list;
  }
  (** [urls]: every [url()], to be replaced by its final address. [warnings]: invalid declarations
      CSS would drop silently. [imports]: every file read through [@import], for the dependency
      graph. *)

  val bundle : minify:bool -> sheet list -> result list
  (** Lightning CSS: [@import]s inlined, lowered for modern browsers, minified. *)
end

module Js : sig
  type entry = { id : string; path : string; code : string; loader : string }
  (** [path] is the entry's real path (imports and npm packages resolve from its folder); [code] its
      rendered contents. [loader] is [js], [ts], [tsx] or [jsx]. *)

  type output = { path : string; code : string }
  (** Relative to the output folder: entries and the chunks they share. *)

  type result = {
    outputs : output list;
    entries : (string * string) list;  (** Entry id to its output path. *)
    imports : (string * string list) list;  (** Output path to the chunks it imports. *)
    errors : problem list;
    warnings : problem list;
  }

  val bundle :
    minify:bool -> splitting:bool -> outdir:string -> ?modules:entry list -> entry list -> result
  (** esbuild: every page's JS in one build. With [splitting], code shared by entries becomes chunks
      emitted once. [modules] are served from memory like entries (rendered templates) but are not
      entry points. *)
end

module Image : sig
  type info = {
    path : string;
    format : string;  (** jpeg, png, webp, gif or svg; empty when unreadable. *)
    width : int;
    height : int;  (** As displayed: after EXIF orientation. *)
    alpha : bool;
    animated : bool;
    error : string;  (** Empty when the image was read. *)
  }

  val probe : string list -> info list
  (** Formats and sizes from the headers only, one per file in order, in parallel. *)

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

  type job = { src : string; outs : out list; fonts : string list }
  (** [fonts]: font files for the text of an SVG source. *)

  type written = { path : string; width : int; height : int; bytes : int; error : string }

  type result = {
    src : string;
    width : int;
    height : int;  (** The source as decoded and oriented. *)
    error : string;
    outs : written list;
  }

  val encode : job list -> result list
  (** Each source decoded once (orientation applied, colour converted to sRGB, metadata dropped),
      every variant written atomically, all jobs in parallel. One result per job, in order. *)
end
