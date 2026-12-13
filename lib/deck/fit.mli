(** Whether every slide's text fits its box (rewrite/deck.md 5): Blitz lays out the slides print's
    own HTML ({!Slide_html}, the embedded faces, the design's lines) once per deck, with every notes
    page's text box beside the slides, and each marked box is held to what its blocks need. A title
    wraps to at most three lines on the cover and two elsewhere; a body, a column, a statement or a
    subtitle needs at most its box less the inset; the notes at most their box under the slide on
    each paper. As data: the checks turn it into [deck.design] findings. *)

type over =
  | Lines of { slide : int; lines : int; room : int }  (** A title that wraps to too many lines. *)
  | Box of { slide : int; part : Slide_html.part; need : float; have : float }
      (** Text that needs [need] pt of a box whose text gets [have] pt. *)

val measure :
  Slide_html.ctx ->
  papers:Lfm_office.Paper.t list ->
  lang:string ->
  Slide.t list ->
  (over list, string) result
(** Every overflow of the deck: the slides' boxes in the order they are written, then the notes on
    each of [papers] in turn. One layout. [Error] when it could not run. *)

type piece = {
  block : int;  (** The block's index in the slide's body. *)
  box : Design.box;
      (** Where the print set it on the slide, pt: from its first element's left edge and width,
          from the top of its first element to the foot of its last (a list's items together). *)
  rows : float list;  (** A table's row heights, pt, head first; [[]] for any other block. *)
}
(** A block of a content slide's body as the slides print laid it out. *)

type t = {
  overs : over list;  (** As {!measure} gives them. *)
  pieces : (int * piece list) list;
      (** Each content slide's body by slide number, block by block in order; a block the print
          writes nothing for (an image it lacks) has no piece. *)
}

val layout :
  Slide_html.ctx ->
  papers:Lfm_office.Paper.t list ->
  lang:string ->
  Slide.t list ->
  (t, string) result
(** The one layout of {!measure}, with the geometry the .pptx places its stacked shapes by
    ({!Pptx.write}), so the file and the print cannot drift. *)

val pieces : t -> int -> piece list
(** A slide's pieces by its number; [[]] for a slide that is not a content slide. *)

val message : over -> string
(** Go's wording: ["Slide 3: the title wraps to 3 lines; the slide has room for 2."],
    ["Slide 4: the body needs 352 pt of a 321 pt box and would run off the slide."]; the notes:
    ["Slide 5: the speaker notes need 460 pt of the 436 pt under the slide on A4 and would be cut
     off in the notes print."] *)

val html :
  Slide_html.ctx ->
  papers:Lfm_office.Paper.t list ->
  lang:string ->
  Slide.t list ->
  string * Slide_html.mark list
(** The document {!measure} lays out: every slide as the slides print sets it, then each paper's
    notes boxes, one section a page; and its marks in document order. *)
