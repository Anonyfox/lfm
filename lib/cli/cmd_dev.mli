(** [lfm dev [path]]: a live preview, recompiled on every change (section 9). *)

val run : json:bool -> Args.parsed -> int
(** Start, attach to or stop the site’s preview. *)

val detached : string -> int
(** Enter the same server with the site lock inherited from the hook starter. *)
