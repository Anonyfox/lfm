(** An encoded image (6.2): what is made from which source, its cache entry keyed by every input
    (source bytes, operation, the encoder's own key, fonts, an SVG's image files), and its
    content-hashed name under [_assets/]. *)

type op =
  | Webp of int  (** A WebP at this width. *)
  | Social  (** The 1200×630 JPEG share image. *)
  | Icon of Icons.size

type t = private {
  src : string;  (** The source as encoded: a rendered SVG lives in the cache. *)
  display : string;  (** The path the author wrote: an SVG's image files are beside it. *)
  op : op;
  cache_file : string;
  mutable name : string;  (** After {!encode}, inside [_assets/]. *)
  fonts : string list;  (** Font files for an SVG's text (share cards). *)
  width : int;
  mutable bytes : int;  (** After {!encode}. *)
  mutable failed : Lfm_native.Image.failure option;
      (** After {!encode}: why it could not be made. *)
}

val box : t -> (int * int) option
(** Width and height of a variant made to a fixed box (share card, icon); [None] for a WebP, whose
    height follows its source. *)

type registry
(** The variants of one compile, each once however often it is asked for. Not shared across domains:
    variants are planned on one. *)

val registry : root:string -> file_digest:(string -> string) -> string -> registry
(** Variants cached in this folder; an SVG source reads image files only inside [root].
    [file_digest] names the bytes of a font or an SVG's image file (["-"] for one that cannot be
    read); each is asked once per file and compile. *)

val get : registry -> digest:string -> display:string -> ?fonts:string list -> string -> op -> t
(** [get r ~digest ~display src op]: the variant of [src] (whose bytes hash to [digest]); its file
    name comes from [display], the path the author wrote. *)

val all : registry -> t list

val encode : registry -> (int * float, string) result
(** Encode every variant the cache lacks, in one call: how many and in how many seconds, or why the
    encoder failed as a whole. Each variant's [bytes] or [failed] is set. *)

val ok : t -> bool

val data_url : t -> string option
(** The encoded file as a data: URL; [None] when its bytes are gone. *)
