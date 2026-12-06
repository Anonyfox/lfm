(** The document head's sharing and icon tags, read and written as plain text. *)

val key : Lfm_tmpl.Html.Attr.t -> string option
(** A [<meta>]'s property, else its name, lowercase. *)

val metas : Lfm_tmpl.Html.node list -> (string, string) Hashtbl.t
(** Every [<meta>]'s content by key; the first wins. *)

val title : Lfm_tmpl.Html.node list -> string option

val links : Lfm_tmpl.Html.node list -> string -> bool
(** Whether a [<link>] has this [rel] token. *)

val meta : string -> string -> string -> Lfm_tmpl.Html.node
(** [meta "property" "og:image:width" "1200"]. *)

val insert :
  after:(string option -> bool) ->
  Lfm_tmpl.Html.node list ->
  Lfm_tmpl.Html.node list ->
  Lfm_tmpl.Html.node list
(** Insert after the last [<meta>] whose key satisfies [after], keeping sharing tags together early
    in the document; at the end of [<head>] when none does. *)
