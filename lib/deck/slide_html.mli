(** A slide as HTML (spec/deck.md 5, survey 5.1): the shared rendering of the prints, the shots and
    the preview, on a 960 × 540 pt page with exactly {!Design}'s boxes and sizes. Text sets at
    {!Design.t.line} and titles at {!Design.t.head_line}, the line every app may give it, so the fit
    check is this layout and nothing else. Every text box a slide or a notes page holds is reported
    through [mark] as it is written, in document order, and carries [data-fit]: what {!Fit} reads
    back from Blitz's layout. *)

type ctx = {
  design : Design.t;
  fonts : Lfm_office.Fonts.t;
  pictures : (string, Lfm_office.Images.picture) Hashtbl.t;  (** By source. *)
  inline : bool;
      (** Faces and pictures inside the HTML, for a page that stands alone; otherwise linked, as
          {!files}. *)
}

type part =
  | Title
  | Sub  (** A cover's or section's line under the title. *)
  | Body
  | Left
  | Right
  | Statement
  | Notes of Lfm_office.Paper.t  (** The notes under the slide on a notes page of this paper. *)

type mark = {
  slide : int;
  part : part;
  size : float;  (** The text's size, pt. *)
  line : float;  (** Its line factor. *)
  box : Design.box;  (** The box, pt; its text gets the box less {!Design.t.pad} on each side. *)
}
(** A text box as written: [data-fit] on a [div] whose children are the box's blocks. *)

val part_name : part -> string
(** As findings name it: [the title], [the subtitle], [the body], [the left column],
    [the right column], [the statement], [the speaker notes]. *)

val faces : ctx -> string
(** Every face of the theme's families as [@font-face] rules, each family once, in a stable order.
*)

val files : ctx -> (string * string) list
(** What the HTML links, each by its path from the page's base. *)

val served : ctx -> base:string -> Lfm_native.Style.file list
(** {!files} at their URLs under [base]. *)

val style : Design.t -> string
(** The CSS of slides and notes pages. *)

val slide : ?mark:(mark -> unit) -> ctx -> Buffer.t -> Slide.t -> unit
(** [<section class="slide LAYOUT">]: the layout's accent bar, title, body and number, placed at the
    design's boxes. A content slide stacks its blocks in the body box (text, tables, boxes as tinted
    quotes); quiz answers carry letters, check boxes are drawn, not glyphs. *)

val shares : ctx -> width:float -> Lfm_lang.Markdown.table -> float list
(** {!Lfm_office.Columns.shares} of a slide's table [width] pt wide, as the print and the [.pptx]
    both set it. *)

val text :
  ?quiz:Lfm_lang.Markdown.block ->
  ctx ->
  Buffer.t ->
  size:float ->
  width:float ->
  Lfm_lang.Markdown.block list ->
  unit
(** Blocks as the slide's paragraphs: the first flush, the next half a line below; list items a
    third of a line apart, indented by {!Design.indent} a level. [quiz] is the list that gets
    letters. *)

val pieces : ctx -> Lfm_lang.Markdown.block -> int
(** How many elements {!text} writes for a block, each a child of its box: one for a paragraph,
    heading, box, table or placed picture, one an item for a list, none for what has no place on a
    slide. *)

val notes :
  ?mark:(mark -> unit) -> ctx -> Buffer.t -> Lfm_office.Paper.t -> answer:string -> Slide.t -> unit
(** A notes page's text box at its place on the paper: the slide's notes at 12 pt, then [answer] and
    the quiz's letters in bold when the slide asks a question. *)

val document : lang:string -> title:string -> css:string -> ctx -> string -> string
(** A whole document: the faces, {!style}, [css] and the body's HTML. *)

type words = {
  quiz : string;
  name : string;
  date : string;
  key : string;
  answer : string;
  attendance : string;  (** The attendance sheet's heading after the title. *)
  trainer : string;
  place : string;
  topics : string;
  signature : string;
}

val words : string -> words
(** The prints' wording by the language's base: en, de, fr, es; others in English. *)

val esc : string -> string
