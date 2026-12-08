(** The site's base URL (its [url], without a trailing slash), split once into origin and path:
    ["https://example.com/docs"] is ["https://example.com"] and ["/docs"]. A site without one has
    [None], never an empty string. *)

type base = private { origin : string; path : string }

val base : string -> base option
(** From the config's [url] as the schema accepted it; [None] for [""]. *)

val to_string : base -> string
val origin : base -> string

val path : base option -> string
(** The path pages sit under, without a trailing slash: ["/docs"], or [""] at the host's root. *)

val base_path : base option -> string
(** The path every page and asset sits under, with a trailing slash: ["/docs/"], or ["/"]. *)

val absolute : base option -> string -> string
(** A root-absolute path as an absolute URL on the site's origin; unchanged without a base URL. *)

val at_host_root : base option -> bool
(** The site is the whole host, so it owns robots.txt. *)
