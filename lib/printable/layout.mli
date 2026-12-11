(** Each edition laid out as printed (rewrite/printable.md 5, steps 3–4): Blitz at the paper's size
    in the print media type, the same engine and fonts as every page, ready for the checks
    ({!Paper_checks}) as a printed page ({!Lfm_check.Page.paper}). *)

val origin : string
(** The URL editions are laid out at: their folder's files are served under it. *)

type laid = {
  edition : Build.edition;
  doc : Lfm_native.Style.doc;
  dom : Lfm_check.Dom.t;
      (** The document as the browser builds it, in the engine's order, each element with its line.
      *)
  sections : int array;  (** Each page's section, by element index. *)
  page : Lfm_check.Page.t;
      (** The edition as the checks read it: its tree, lines, styles, paper and the page concept's
          look. *)
}

val files :
  dir:string -> components:Lfm_tmpl.Component.t list -> (Lfm_native.Style.file * string) list
(** What the documents load, each with its path on disk: every file in the printable's folder but
    its template, data and listing, at {!origin}; each component's files under [_shared/<name>/]. *)

val lay_out :
  ?par:Lfm_par.t ->
  ?look:Build.look ->
  ?copy:Lfm_check.Page.copy ->
  file:string ->
  files:(Lfm_native.Style.file * string) list ->
  Build.edition list ->
  (laid list * Lfm_base.Diagnostic.t list, string) result
(** Each edition as the browser builds it from its bytes (implied elements such as a table's [tbody]
    included, each at its parent's line), styled and laid out; markup the parser repairs is a
    [printable.markup] finding. [look]: the page concept's typefaces and palette, which the pages
    hold to ([printable.look]); [copy]: the project's copy policy, as on its pages. [Error]: an
    engine failed. *)
