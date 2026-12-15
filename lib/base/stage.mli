type ('input, 'value) t
(** A typed stage over the generational memo. Outside a compile the function always runs. *)

val create : unit -> ('a, 'b) t
val ambient : date:string -> options:string list -> Digest.t
val active : unit -> bool
val sources : string -> unit
val run : scope:string -> ambient:Digest.t -> (unit -> 'a) -> 'a
val snapshot : Snapshot.t -> unit
val forget : string -> unit

val worker : unit -> (unit -> 'a) -> 'a
(** Inherit the calling stage and its recorder in a parallel job. *)

val get :
  ?equal:('a -> 'a -> bool) ->
  ?valid_value:('b -> bool) ->
  ?keep:('b -> bool) ->
  ('a, 'b) t ->
  string ->
  'a ->
  (unit -> 'b) ->
  'b
(** [get stage page input make] reuses a complete answer while its inputs and reads agree. *)

val find :
  ?equal:('a -> 'a -> bool) -> ?valid_value:('b -> bool) -> ('a, 'b) t -> string -> 'a -> 'b option

val compute : ?keep:('b -> bool) -> ('a, 'b) t -> string -> 'a -> (unit -> 'b) -> 'b
(** Split lookup and recording for stages batching their misses into one native call. *)

val batch :
  ('a, 'b) t ->
  key:('r -> string * 'a) ->
  make:('r list -> ('b list, 'e) result) ->
  record:('b -> unit) ->
  'r list ->
  ('b list, 'e) result
(** Run the uncached requests in one call. [record] observes the disk inputs the engine reports for
    each answer. *)
