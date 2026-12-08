(** What a reader sees of a page, as markup decides it. Rules that ask "is there text here" agree on
    the answer through this module. *)

val never_shown : string -> Lfm_html.Html.Attr.t -> bool
(** An element no reader sees, by name and attributes: [hidden], [aria-hidden="true"] (any case),
    [script], [style], [template], [noscript]. *)

val initial :
  ?skip:(string -> Lfm_html.Html.Attr.t -> bool) ->
  (string -> unit) ->
  Lfm_html.Html.node list ->
  unit
(** Each text a reader sees when the page loads without scripts, in order, escaped as in the tree:
    leaving out what is {!never_shown}, embedded media and form fields ([svg], [canvas], [iframe],
    [object], [textarea], [select]), a closed [<dialog>], and of a closed [<details>] all but its
    summary. [skip]: what a rule leaves out besides. *)

val has_initial : ?skip:(string -> Lfm_html.Html.Attr.t -> bool) -> Lfm_html.Html.node list -> bool
(** Some {!initial} text that is not blank; stops at the first. *)
