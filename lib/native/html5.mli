(** HTML5 parsing of pages lfm did not build (6.5), through html5ever: decoded as browsers decode
    them (byte-order mark, the transport's charset, the [<meta>] prescan, UTF-8), parsed as browsers
    parse them (implied elements, foster parenting, the adoption agency, nesting capped at 512 as
    Blink caps it), and read into lfm's own tree, so one rule library serves both. *)

type input = {
  bytes : string;
  charset : string option;  (** The transport's charset (HTTP [Content-Type]), when there is one. *)
}

type quirks = No_quirks | Limited_quirks | Quirks

type doc = {
  nodes : Lfm_html.Html.node list;
      (** Text and attribute values escaped as in lfm's own trees; the bodies of script, style and
          the other raw-text elements kept as written; SVG and MathML names in their case. *)
  lines : int array;
      (** The source line of each element, in pre-order (template contents included); an element the
          parser implied (html, head, body, tbody) has the line of the token that implied it. *)
  encoding : string;  (** The encoding the bytes were read in, by its standard name. *)
  malformed : bool;  (** Some bytes were not valid in it and became U+FFFD. *)
  quirks : quirks;
  errors : (int * string) list;  (** Parse errors with their lines: the first 200. *)
  error_count : int;  (** All of them. *)
}

val parse :
  ?par:Lfm_par.t ->
  ('k * input) list ->
  (('k * (doc, string) Stdlib.result) list, string) Stdlib.result
(** Every document in one call, parsed in parallel, answered in order; their trees are read on
    [par]. A document's own [Error]: over 64 MiB, or a parser failure; the outer [Error]: the engine
    failed. *)
