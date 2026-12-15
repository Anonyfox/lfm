(** Local clients and the process lifetime, owned by the event loop. *)
type origin = Terminal | Hook

type t

val create : root:string -> url:string -> mode:Lfm_agent.Rpc.watch_mode -> origin -> t
(** The running site, with its immutable startup origin and first idle deadline. *)

val mode : t -> Lfm_agent.Rpc.watch_mode
(** The filesystem policy selected at startup. *)

val browsers : t -> int -> unit
(** Set the number of open browser event streams. *)

val foreground : t -> bool
(** Whether a request, browser or terminal is waiting for work. *)

val log : t -> line:string -> pins:string list -> unit
(** Publish a completed run to waiting requests and attached terminals. *)

val stop : t -> int -> unit
(** Request shutdown with this exit code. The current compile finishes first. *)

val serve :
  t ->
  sw:Eio.Switch.t ->
  clock:_ Eio.Time.clock ->
  slots:Sockets.t ->
  socket:Unix.file_descr ->
  check:(Lfm_agent.Rpc.request -> Lfm_agent.Rpc.answer) ->
  exclusive:((unit -> unit) -> unit) ->
  unit
(** Answer local requests and arm the idle deadline. [exclusive] serialises a build change with the
    site’s compiles. *)

val signals : t -> sw:Eio.Switch.t -> unit
(** Connect termination signals to the event loop before installing the watch. *)

val await : t -> int
(** Wait for shutdown or a signal and return its exit code. *)
