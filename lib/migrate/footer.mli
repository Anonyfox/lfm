(** Go lfm's built-in footer, which the new lfm retired (design 3): the same markup and styles as a
    component, for pages that showed it (rewrite/migrate.md 4.2). *)

val component : urls:(string * string) list -> Lfm_base.Json.t -> (string * string) option
(** The footer's markup and its stylesheet, from Go's [footer] settings ([{}] for the defaults) and
    the page's [urls] as they are written into templates, without the credits Go locked into it;
    [None] when the credits were all it held. *)
