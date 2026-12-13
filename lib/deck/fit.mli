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
