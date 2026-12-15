(** Standalone builds use the same recorded reads as a compile. Within a compile the product stage
    owns the answer. *)

type ('key, 'a) t
(** Standalone results indexed by folder and input. *)

val create : unit -> ('key, 'a) t
(** An empty memory for one kind of deliverable. *)

val standalone :
  ('key, 'a) t ->
  dir:string ->
  ?today:Lfm_research.Day.t ->
  ?valid_value:('a -> bool) ->
  ?sources:(unit -> string list) ->
  key:(unit -> 'key) ->
  (unit -> 'a) ->
  'a
(** Outside a compile, reuse an unchanged input while its reads and [valid_value] still hold. Record
    [dir] and any additional [sources] on a miss. A compile calls the builder directly. *)

type 'a product = (Digest.t, 'a * (string * bool) list) t
(** A product and the path availability checks made while building it. *)

val find_or_make : 'a product -> ?also:string -> Context.input -> (Context.input -> 'a) -> 'a
(** The builder receives the input with path lookups recorded for revalidation. [also] supplies any
    extra input bytes. *)
