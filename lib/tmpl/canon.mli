(** The canonical form of a template, for lfm fmt (section 7): every tag ([{{ }}], [{% %}], [{# #}])
    written one way, Python's [True], [False] and [None] lowercased; text, HTML and white space kept
    byte for byte, [{% raw %}] blocks too. *)

val template : file:string -> string -> (string, string) result
(** The canonical source, proven to parse to the tree the original does; or why there is none (the
    template does not parse). *)

val formatted : string -> bool
(** Whether the source is canonical already (a template that does not parse counts as formatted: its
    own findings say why). Cheaper than {!template}: nothing is proven. *)

val expr : Ast.expr -> string
(** An expression printed canonically: it parses back to itself. *)
