(** The oracle (6.1): the bytes lfm ships, parsed by a real HTML5 parser and compared with the tree
    every rule checked. A page whose markup the browser repairs (a block inside a paragraph, text in
    a table, content in the head, nested links) is an [html.syntax] error at its template: visitors
    would get another page than the one lfm checked. *)

type page = {
  file : string;  (** The template findings point at. *)
  tree : Lfm_html.Html.node list;  (** What the rules checked. *)
  bytes : string;  (** What ships: [tree] serialised. *)
}

type read = {
  page : page;
  browser : Lfm_html.Html.node list;
      (** The tree the browser builds: what the rules check, so they see implied elements and any
          repair as visitors get them. [page.tree] when the parser could not answer. *)
  at : (int -> Lfm_html.Html.at) option;
      (** Where each of the browser's elements (pre-order) was written in the templates, up to the
          first repair; implied elements and those after a repair are {!Lfm_html.Html.nowhere}. *)
}

val check : ?par:Lfm_par.t -> page list -> Lfm_base.Diagnostic.t list * read list
(** Every page in one parser call; the comparisons on [par]. Pages are read in order. *)
