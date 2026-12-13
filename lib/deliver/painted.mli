(** Listing images by the digest of everything that makes them (design 6.6): in this process's
    memory, and on disk in the folder compile names ([.lfm/listing]), so a new process paints only
    what changed. Every deliverable's listing images go through it. *)

val at : string -> unit
(** The folder this process keeps images in, from now on; with another folder than before, what
    counts as used starts over. *)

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

val sweep : unit -> unit
(** Every image in the folder this process neither took nor stored since {!at}, deleted: after a
    full build, the folder holds what the site uses. *)

val forget : unit -> unit
(** No folder, nothing in memory: for tests. *)
