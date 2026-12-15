type t
(** Descriptors used by the local and browser servers. *)

val reserve : sw:Eio.Switch.t -> t
(** Reserve low descriptor numbers for clients before kqueue opens the site. *)

val with_fd : t -> Unix.file_descr -> (Unix.file_descr -> 'a) -> 'a
(** Use a descriptor that fits in the event loop’s poll array for this call. *)

val serve :
  t ->
  Eio_unix.Net.listening_socket_ty Eio.Resource.t ->
  (Eio_unix.Net.stream_socket_ty Eio.Resource.t -> unit) ->
  'a
(** Serve each client on a descriptor the event loop can poll. *)
