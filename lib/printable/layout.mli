(** Each edition laid out as printed (rewrite/printable.md 5, steps 3–4): Blitz at the paper's size
    in the print media type, the same engine and fonts as every page, and the checks that need the
    layout. Every finding is grouped by where it was written, with the pages it is on. *)

val origin : string
(** The URL editions are laid out at: their folder's files are served under it. *)

val px_per_mm : float

val min_text_pt : digital:bool -> float
(** The smallest text that prints legibly: 10 pt on paper, 12 pt on the tablet. *)

val min_line_pt : float
(** The thinnest line printers keep: 0.5 pt. *)

type laid = {
  edition : Build.edition;
  doc : Lfm_native.Style.doc;
  dom : Lfm_check.Dom.t;
      (** The document as the browser builds it, in the engine's order, each element with its line.
      *)
  sections : int array;  (** Each page's section, by element index. *)
  page : Lfm_check.Page.t;
      (** The edition as the page checks read a page: its tree, lines and styles, the paper as every
          screen. *)
}

val files :
  dir:string -> components:Lfm_tmpl.Component.t list -> (Lfm_native.Style.file * string) list
(** What the documents load, each with its path on disk: every file in the printable's folder but
    its template, data and listing, at {!origin}; each component's files under [_shared/<name>/]. *)

val lay_out :
  ?par:Lfm_par.t ->
  file:string ->
  files:(Lfm_native.Style.file * string) list ->
  Build.edition list ->
  (laid list * Lfm_base.Diagnostic.t list, string) result
(** Each edition as the browser builds it from its bytes (implied elements such as a table's [tbody]
    included, each at its parent's line), styled and laid out; markup the parser repairs is a
    [printable.markup] finding. [Error]: an engine failed. *)

val check :
  ?look:Build.look ->
  file:string ->
  files:(Lfm_native.Style.file * string) list ->
  laid ->
  Lfm_base.Diagnostic.t list
(** [file]: the template, where a finding without a line of its own points; [look]: the page
    concept's typefaces and palette, which the pages hold to ([printable.look]). *)

val prose :
  file:string ->
  laid ->
  (string * Lfm_base.Diagnostic.location) list * (string * Lfm_base.Diagnostic.location) list
(** The edition's prose for the copy rules: each block of text with where it was written, each
    distinct text once, tables left out; then the blocks whose author documented a reason
    ([data-reason]), apart. *)

val pages_text : int list -> string
(** "page 3", "pages 3–5", "pages 2, 4 and 7". *)
