(** What a page says about itself, read in one walk per page (a fact): its [<html>] element and
    language, its [<body>], and every [<meta>] by key. Rules ask here instead of scanning the page
    each in its own way. *)

val html : Ctx.t -> int option
(** The first HTML [<html>] element. *)

val lang : Ctx.t -> string
(** Its [lang] as written, trimmed; [""] when there is none. *)

val body : Ctx.t -> int option
(** The first HTML [<body>] element. *)

val metas : Ctx.t -> (string * int) list
(** Every [<meta>] outside templates with its key, in document order. The key is its [property]
    (Open Graph's attribute), else its [name], trimmed and lowercased: [og:image], [description]. *)

val meta : Ctx.t -> string -> int list
(** The [<meta>] elements with this key. *)

val content : Ctx.t -> string -> string
(** The first one's [content], trimmed; [""] when there is none. *)
