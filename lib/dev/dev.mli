(** lfm dev (section 9): the site served on 127.0.0.1 from its output, recompiled through the
    compile service the agent hook shares whenever a file under it changes. Browsers reload only
    when their page changed, swap stylesheets in place when only those changed, and show a page's
    errors over its last good version; /_dev/ lists every page with its findings. *)

type change = { reload : string list; css : string list }

val diff : (string * string) list -> (string * string) list -> change
(** What a compile did to the pages, given each page's URL path and HTML before and after. *)

type outcome =
  | Served  (** Until stopped. *)
  | Already of string  (** Another lfm dev serves the site, at this URL. *)
  | Failed of string

val run :
  ?par:Lfm_par.t ->
  ?port:int ->
  ?open_:bool ->
  print:(string -> unit) ->
  Lfm_site.Discover.project ->
  outcome
(** Serves until interrupted; [port] (default 8080) or the next free one, [0] for any. *)
