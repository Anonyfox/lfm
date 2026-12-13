(** One deck of one language (rewrite/deck.md 3, 4): its front matter and its slides, read in the
    slides dialect of {!Lfm_lang.Markdown} and shaped into {!Slide.t}: the title from the first
    heading or [::: title], the layout from what remains, the quiz, the notes. *)

type t = {
  key : string;  (** The file name without [.md]. *)
  lang : string;
  file : string;  (** As findings name it. *)
  title : string;
  minutes : int;  (** The speaking time, 1 to 600; 0 when not planned. *)
  planned : int;  (** The slides it must have, 1 to 500; 0 when not planned. *)
  attendance : bool;  (** [attendance: true] (or [yes]): the deck prints an attendance sheet. *)
  slides : Slide.t list;
}

val read : key:string -> lang:string -> file:string -> string -> t * Lfm_lang.Markdown.problem list
(** A deck and its [deck.source] problems in line order: the parser's, the front matter's (unknown
    keys, a speaking time or slide count that is none, an [attendance] other than [true] or [yes],
    no title) and every slide's: content that has no place on a slide (a second [::: title], a
    form), a second [#] or [##], columns other than two or beside more content, a picture beside
    more content, a table, picture, box or columns inside a column or a box, a quiz inside a box or
    columns or two on one slide, a [::: title] subtitle and a paragraph on a cover or section, notes
    holding more than text, lists and tables, and empty slides. *)

val walk : (Lfm_lang.Markdown.block -> unit) -> Lfm_lang.Markdown.block list -> unit
(** Every block, boxes and columns entered. *)

val texts : t -> (int * string) list
(** Every text the audience or the presenter reads, with its line: the front matter's title at line
    1, each slide's title and line under it at the slide's line, every block of its body and its
    notes, image descriptions. *)

val words : Lfm_lang.Markdown.block list -> int
(** The words blocks show (between runs of white space), boxes, columns and tables entered. *)

val quizzes : t -> int
(** The slides that ask a question. *)
