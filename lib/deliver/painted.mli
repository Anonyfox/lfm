(** Listing images by the digest of everything that makes them (design 6.6): in this process's
    memory, and on disk in the folder compile names ([.lfm/listing]), so a new process paints only
    what changed. Every deliverable's listing images go through it. *)

type image = { name : string; jpeg : string }
(** A listing image: its file name in the package and its JPEG. *)

(** The frame every listing image is painted in: what shops show, at the sizes they take. *)
module Frame : sig
  val width : int
  (** 1500 CSS pixels, painted at {!scale}: 3000 pixels. *)

  val height : int
  (** 1125: 4:3, what Etsy crops least. *)

  val scale : float

  val max_images : int
  (** 20: the most a shop shows (Etsy, Ko-fi). *)

  val base : string
  (** The address pages are painted at; their files are served under it. *)

  val tick : string
  (** A check mark drawn in SVG, not typed: a character the Look's faces lack would be drawn from
      the machine's fonts, so the image would differ from one machine to the next. *)

  val headline : avg:float -> string -> int * int
  (** A product's name as large as one line of 1380 px holds it, 88 px down to 56 px, then more
      lines: its size and height, from [avg] (the face's average advance per em) and its length. *)

  val page_url : string -> string
  (** Where a page image (JPEG bytes) is served to the painter: [pages/<digest>.jpg]. *)
end

val listing :
  ?base:string ->
  files:Lfm_native.Style.file list ->
  (string * string) list ->
  (image list, string) result
(** Listing images ([name], HTML) painted in the {!Frame}, each within the 1 MB shops take
    ({!Shops.image_bytes}); [files]: what the pages load, served under [base] ({!Frame.base}). *)

type generation
(** The obsolete files identified by one completed build in its own cache folder. *)

val at : string -> (unit -> 'a) -> 'a * generation
(** Run a build with this listing folder, including its parallel workers. Images used by unchanged
    products count too. Discard the generation on any failure. *)

val key : string list -> string
(** A key from everything an image is made from. *)

val cached : string -> (unit -> (string, string) result) -> (string, string) result
(** The image of a key, made by the function only when neither memory nor the folder holds it. *)

val paint :
  ?limit:int ->
  files:Lfm_native.Style.file list ->
  base:string ->
  width:int ->
  height:int ->
  scale:float ->
  (string * string) list ->
  ((string * string) list, string) result
(** Pages ([name], HTML) painted as JPEGs at [width] × [height] CSS pixels and [scale], each at most
    [limit] bytes; those kept before taken as they are. Each (name, JPEG), in order. *)

val painted : unit -> int
(** Images painted, not taken from a store, by this process so far. *)

val sweep : generation -> unit
(** Remove obsolete listing files only after successful full publication under the site lock. *)

val forget : unit -> unit
(** Empty the in-memory cache for tests. *)
