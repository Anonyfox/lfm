(** File references in rendered HTML (5.4, 6.2): which attributes name files, and where a relative
    path leads from the file it is written in. *)

type kind =
  | Img  (** [<img src>]: responsive WebP variants. *)
  | Candidates  (** A [srcset] candidate: one WebP at its own size. *)
  | Picture  (** A still image elsewhere (poster, style url()): one WebP at its size. *)
  | Social  (** [og:image] and the like: a file by nature. *)
  | Icon  (** [<link rel=icon>] and kin: a file by nature, kept as it is. *)
  | File  (** Anything else: downloads, media, fonts; shipped as it is. *)

val append_to :
  string -> Lfm_tmpl.Html.node list -> Lfm_tmpl.Html.node list -> Lfm_tmpl.Html.node list * bool
(** [append_to name extra tree]: [extra] appended to the first element called [name]; [false] when
    there is none. *)

val absolute : string -> string
(** Absolute and normalised ([.] and [..] folded), so paths compare as strings. *)

val attr : (string * string option) list -> string -> string option
(** An attribute's value; [None] when absent or boolean. *)

val local : string -> bool
(** A path into the project: relative, without a scheme or a template brace. *)

val split : string -> string * string
(** The path and its fragment; a query is dropped (assets are content-hashed). *)

val unpercent : string -> string
(** Percent-escapes decoded, so "my%20photo.jpg" names the file on disk. *)

val candidates : string -> (string * string) list
(** A [srcset] as (url, descriptor) pairs. *)

val walk :
  dir_of:(string -> string) ->
  ?el:
    (dir:string ->
    origin:string ->
    string ->
    (string * string option) list ->
    (string * string option) list) ->
  f:(dir:string -> origin:string -> kind:kind -> string -> string) ->
  origin:string ->
  Lfm_tmpl.Html.node list ->
  Lfm_tmpl.Html.node list
(** Every attribute value that names a file mapped through [f], called with the folder of the file
    it was written in ([dir_of] of the node's origin) — including each [srcset] candidate and each
    [url()] of a [style] attribute — and every [Origin] mark removed. [el] sees each element's name
    and attributes first and may rewrite them all (an image gains a [srcset]). *)

val iter :
  dir_of:(string -> string) ->
  ?el:(dir:string -> origin:string -> string -> (string * string option) list -> unit) ->
  f:(dir:string -> origin:string -> kind:kind -> string -> unit) ->
  origin:string ->
  Lfm_tmpl.Html.node list ->
  unit
(** The same visit as {!walk}, building nothing. *)
