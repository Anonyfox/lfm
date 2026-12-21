type ('input, 'value) t
(** A typed stage over the generational memo. Outside a compile the function always runs. *)

val create : unit -> ('a, 'b) t
(** A stage with no remembered results. Each project keeps its own generation. *)

val build_id : string
(** The executable’s identity at startup. Replacing the binary does not change it mid-run. *)

val ambient : date:string -> options:string list -> Digest.t
(** The identity of a run’s non-file inputs, including the executable, date, environment and
    options. *)

val active : unit -> bool
(** Whether the calling thread is inside a run. *)

val sources : string -> unit
(** Record the files and listings of a source folder read by a native engine. *)

type trace
(** The reads and upstream results used by a single live build. *)

val trace : early:(Diagnostic.t -> int -> unit) -> trace
(** A fresh trace. [early] receives errors as pages finish, with the remaining count. *)

type inputs
(** The reverse index of one completed trace. *)

val inputs : ?previous:inputs -> trace -> inputs
(** Index the reads that changed since the preceding run. *)

val changed : inputs -> string list
(** Compare recorded reads with disk and return the paths that differ. *)

val stamp : inputs -> string -> Fs.stamp option option
(** The file's recorded lookup. [Some None] if absent, [None] without a lookup. *)

val consumers : inputs -> string -> string list
(** The pages and intermediate results which read this input. *)

val relate : Diagnostic.t -> string list -> unit
(** Record the other pages named by a site finding. *)

val related : inputs -> Diagnostic.t -> string list
(** The other pages participating in this site finding, empty for a local finding. *)

val depend : string -> string list -> unit
(** Connect a page to the upstream inputs chosen by its stage. *)

val early : Diagnostic.t list -> int -> unit
(** Report errors from a completed stage while verification continues. *)

val run : ?trace:trace -> scope:string -> ambient:Digest.t -> (unit -> 'a) -> 'a
(** Run a compile for [scope]. Only results used in this run survive to the next. *)

val produced : string -> Fs.stamp -> unit
(** Record the exact stamp of an immutable cache file just installed atomically by this run. *)

val snapshot : Snapshot.t -> unit
(** Use these observations to validate earlier reads for the rest of the current run. *)

val forget : string -> unit
(** Discard every stage result for this project. *)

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

val disk_key : string -> 'a -> string option
(** The name of [page]'s result for this input under the current run's ambient, the same in every
    process: 32 hex digits. [None] outside a run. *)

val export : ('a, 'b) t -> string -> 'a -> string option
(** The result [compute] recorded for [page] and this very input in the current run, with its reads,
    as bytes for a disk cache. [None] when none was kept (an unsettled read, or outside a run). *)

val import : ?valid_value:('b -> bool) -> ('a, 'b) t -> string -> 'a -> string -> 'b option
(** An {!export}ed result, if it is intact and its reads and [valid_value] still hold: kept in
    memory as if computed by this run, its reads recorded as a hit's are. The caller names it by
    {!disk_key}, so the ambient and input match, and only reads bytes lfm itself wrote. *)

type retained
(** The immutable names of cached files used by one stage result. *)

val store : string -> string -> unit
(** Retain and store the bytes through the active compile's cache writer. *)

val with_cache :
  load:(string -> string option) ->
  store:(string -> string -> unit) ->
  (unit -> 'a) ->
  'a * string list
(** Scope the disk cache to this call. Return the file names used, including nested stage hits and
    worker jobs. An exception discards the collection. *)

val cache_lookup : string -> unit -> string option
(** Retain this name for the current result. Read lazily on a memory miss. *)

val get_with_files :
  ?equal:('a -> 'a -> bool) ->
  ?valid_value:('b -> bool) ->
  ('a, 'b * retained) t ->
  string ->
  'a ->
  (unit -> 'b) ->
  'b
(** Like {!get}, remembering the result's cache files and retaining them again on a hit. *)

val find :
  ?equal:('a -> 'a -> bool) -> ?valid_value:('b -> bool) -> ('a, 'b) t -> string -> 'a -> 'b option
(** The previous result if its inputs, reads and [valid_value] still agree, [None] otherwise. *)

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
