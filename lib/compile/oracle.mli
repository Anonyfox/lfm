(** The oracle (6.1): the bytes lfm ships, parsed by a real HTML5 parser and compared with the tree
    every rule checked. A page whose markup the browser repairs (a block inside a paragraph, text in
    a table, content in the head, nested links) is an [html.syntax] error at its template: visitors
    would get another page than the one lfm checked. *)

type page = {
  file : string;  (** The template findings point at. *)
  tree : Lfm_html.Html.node list;  (** What the rules checked. *)
  bytes : string;  (** What ships: [tree] serialised. *)
}

val check : ?par:Lfm_par.t -> page list -> Lfm_base.Diagnostic.t list
(** Every page in one parser call; the comparisons on [par]. *)
