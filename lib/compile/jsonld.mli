(** Structured data (5.7): the page's [jsonld] config rendered into one block in [<head>]. Its
    strings are templates in the JSON context: a string that is exactly one value takes that value
    with its JSON type, any other string gets the values spliced in as text. A handwritten block in
    the templates is an error, so the config is the one source. *)

val templated :
  ?rule:Lfm_base.Rule.t ->
  Lfm_tmpl.Render.env ->
  file:string ->
  key:string ->
  Lfm_tmpl.Value.t ->
  Lfm_base.Json.t * Lfm_base.Diagnostic.t list * Lfm_base.Diagnostic.t list
(** A config value under [key] with its strings rendered as templates in the JSON context, the
    warnings (a string that selects nothing, as [rule]: [jsonld.empty] unless given) and the errors,
    each naming its path under [key]. *)

val place :
  Lfm_tmpl.Render.env ->
  file:string ->
  Lfm_tmpl.Value.t ->
  Lfm_html.Html.node list ->
  (Lfm_html.Html.node list * Lfm_base.Diagnostic.t list, Lfm_base.Diagnostic.t list) result
(** [place env ~file page html]: the tree with the block in its head, and warnings (a value that
    selects nothing, [jsonld.empty]); or the errors. [file] is the page's config file, where
    findings about [jsonld] point. *)
