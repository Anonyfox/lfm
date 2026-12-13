(** A deck's prints (rewrite/deck.md 7.3, 8; survey 5.2 to 5.6): the slides, one 16:9 page a slide;
    the speaker notes on each paper, one page a slide with the slide above its notes, never shrunk;
    the quiz sheet with its answer key on each paper when the deck asks questions, flowing; the
    attendance sheet on each paper when the front matter asks for it; the shots listing images start
    from; and the preview [lfm dev] shows. Laid out by Blitz from {!Slide_html}, written by Krilla:
    no Chrome, no LibreOffice. The same deck gives the same HTML. *)

type pdf = {
  bytes : string;
  pages : int;
  width : float;  (** The page, pt. *)
  height : float;
  scale : float;
      (** The page's points over the layout's at 96 CSS px to the inch: 1 when nothing is shrunk to
          fit the paper (Go's 70 % lesson). *)
}

type t = {
  slides : pdf;
  notes : (Lfm_office.Paper.t * pdf) list;
  quiz : (Lfm_office.Paper.t * pdf) list;  (** [[]] when no slide asks a question. *)
  attendance : (Lfm_office.Paper.t * pdf) list;
      (** The attendance sheet per paper; [[]] unless the front matter asks for it. *)
  slide_shot : string;  (** The first slide, JPEG, 1920 × 1080. *)
  notes_shot : string;  (** The first notes page on the first paper, JPEG, at twice 96 dpi. *)
}

val slides_html : Slide_html.ctx -> lang:string -> title:string -> Slide.t list -> string
(** Every slide, one top-level section a page of 960 × 540 pt. *)

val notes_html :
  Slide_html.ctx -> Lfm_office.Paper.t -> lang:string -> title:string -> Slide.t list -> string
(** A page of the paper a slide: [TITLE · N / TOTAL] at the top, the slide scaled into
    {!Design.notes_page}'s image box, the notes (and a quiz's answer) in its text box. *)

val quiz_html : Slide_html.ctx -> lang:string -> title:string -> Slide.t list -> string option
(** [TITLE: Quiz], name and date lines, every question with its lettered answers and open boxes,
    then the answer key from a new page; [None] when no slide asks a question. *)

val topics : Slide.t list -> string list
(** What the attendance sheet lists as the briefing's contents: every slide title but the cover's,
    as plain text, each once, in order. *)

val attendance_html :
  Slide_html.ctx -> Lfm_office.Paper.t -> lang:string -> title:string -> Slide.t list -> string
(** The attendance sheet on the paper, the record a yearly briefing must leave (DGUV Vorschrift 1
    §4, OSHA, GDPR practice): [TITLE: Attendance], date, trainer and place lines, the {!topics},
    then a Name | Signature table whose empty rows fill the page, measured by the faces' advances.
    When fewer than 15 rows would fit under the topics, the table opens a page of its own under the
    heading again, so its header row heads every page it is on. *)

val preview : Slide_html.ctx -> lang:string -> title:string -> Slide.t list -> string
(** A page for [lfm dev]: every slide at 75 % beside its notes, fonts inline. *)

val make :
  ?attendance:bool ->
  Slide_html.ctx ->
  dir:string ->
  lang:string ->
  title:string ->
  author:string ->
  papers:Lfm_office.Paper.t list ->
  Slide.t list ->
  (t, string) result
(** Every print of a deck in one language; [papers] those of the language, at least one. [dir] is
    the deck's folder, the base the quiz sheet resolves against. *)

type deck = {
  dir : string;  (** The deck's folder, the base the quiz sheet resolves against. *)
  lang : string;
  title : string;
  author : string;
  papers : Lfm_office.Paper.t list;  (** The language's, at least one. *)
  attendance : bool;  (** Print the attendance sheet on every paper. *)
  shown : Slide.t list;  (** The deck's slides. *)
}

val make_all :
  ?par:Lfm_par.t -> Slide_html.ctx -> ('k * deck) list -> ('k * (t, string) result) list
(** Every print of every deck (slides, notes per paper, quiz and attendance sheets per paper) spread
    over [par]'s domains as one list of jobs, each deck's assembled after; keys compared physically.
*)

val problems : t -> slides:int -> string list
(** Go's inspection of the PDFs, as [deck.layout] messages: a print with another page count than
    slides, slides not 16:9, a notes, quiz or attendance print not on its paper, a print shrunk to
    fit. *)
