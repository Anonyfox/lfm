(** lfm dev (section 9): the site served on 127.0.0.1 from its output, recompiled through the
    compile service the agent hook shares whenever a file under it changes. Browsers reload only
    when their page changed, swap stylesheets in place when only those changed, and show a page's
    errors over its last good version; /_dev/ lists every page with its findings. *)

type outcome = Served of int | Failed of string

val open_browser : string -> unit
(** Open the preview URL in the default browser. *)

val run : par:Lfm_par.t -> port:int -> open_:bool -> log:Lfm_tty.Log.t option -> string -> outcome
(** Serve the locked site until shutdown. [None] for [log] means a detached hook start. Port zero
    chooses a free loopback port. *)
