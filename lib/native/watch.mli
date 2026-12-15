(** A site watched for changes, for lfm dev (section 9): native file events, coalesced. *)

type t

val start : root:string -> skip:string list -> (t, string) result
(** Watches everything under [root]; changes under a [skip] folder (the output, the cache) are not
    reported. *)

val next : ?timeout:float -> ?quiet:float -> t -> (string list, string) result
(** The paths of the next change, waiting up to [timeout] seconds (default 1) for it to begin and
    until nothing changed for [quiet] (default 0.02); [[]] when nothing changed in time. Blocks; the
    OCaml runtime is free meanwhile. *)

val ready : t -> Unix.file_descr
(** Readable when a change is queued. Borrowed until [stop]. *)

val drain : t -> (string list, string) result
(** Consume all pending changes without waiting. An empty list means no relevant changes. *)

val with_cookie : t -> string -> (unit -> bool) -> bool
(** Create an exclusive cookie, arm and write it, run the wait and remove the cookie on every exit.
    False if registration or the wait failed. *)

val stop : t -> unit
(** End the watch and release its event descriptor. *)
