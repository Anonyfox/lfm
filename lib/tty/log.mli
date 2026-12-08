(** The one writer of a long-running command (lfm dev, section 9): an append-only log of what
    happened, and a few lines pinned below it that always show what is open now. In a terminal the
    pinned lines are repainted in place, each cut to the terminal's width so none wraps; piped, the
    log alone is written, one plain line per event, and the pinned lines are left out. *)

type t

val create : ?width:(unit -> int) -> out:(string -> unit) -> Tty.caps -> t
(** [caps.links] says the output is a terminal. [width] answers the columns now (a terminal may be
    resized between writes; {!Lfm_native.Term.width} asks the system); 80 by default. *)

val caps : t -> Tty.caps

val line : ?pin:string list -> t -> string -> unit
(** A permanent log line, written above the pinned lines; with [pin], those change in the same
    paint. *)

val pin : t -> string list -> unit
(** The lines pinned below the log, replacing the previous ones; [[]] clears them. *)

val fit : int -> string -> string
(** [fit width s]: [s] cut to [width] visible columns with an ellipsis, its escape sequences
    (colour, links) kept whole and closed. *)
