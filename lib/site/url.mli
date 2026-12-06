(** The site's base URL (its [url], without a trailing slash): ["https://example.com/docs"]. *)

val split : string -> string * string
(** Origin and path: [("https://example.com", "/docs")]; the path is [""] at the host's root. *)

val base_path : string -> string
(** The path every page and asset sits under, with a trailing slash: ["/docs/"], or ["/"]. *)

val absolute : string -> string -> string
(** A root-absolute path as an absolute URL on the site's origin; unchanged without a base URL. *)

val at_host_root : string -> bool
(** The site is the whole host, so it owns robots.txt. *)

val unpercent : string -> string
(** Percent-escapes decoded: ["my%20photo.jpg"] names the file on disk, ["#caf%C3%A9"] the id. A [%]
    not followed by two hex digits stays. *)
