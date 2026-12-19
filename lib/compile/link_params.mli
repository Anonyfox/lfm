(** [linkParams] (section 4): query parameters lfm adds to every link ([a], [area]) whose address
    starts with one of the config's https URL prefixes, the longest prefix that matches deciding.
    Values are templates, rendered with the page. A parameter the link's query already names stays
    as written, and a raw region ({!Lfm_html.Html.Verbatim}) ships as written. Done at render, so
    every check reads the tagged links. *)

val place :
  Lfm_tmpl.Render.env ->
  file:string ->
  Lfm_tmpl.Value.t ->
  Lfm_html.Html.node list ->
  ( Lfm_html.Html.node list * (string * string) list * Lfm_base.Diagnostic.t list,
    Lfm_base.Diagnostic.t list )
  result
(** [place env ~file page html]: the tree with its links tagged; each tagged address with the one
    written, so a rule about the written address ([links.declared]) still judges it; and warnings (a
    value that selects nothing); or the errors. [file] is the page's config file. *)
