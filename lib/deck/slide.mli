(** A deck's slides (rewrite/deck.md 4): each slide's title, layout, body and speaker notes, as the
    slides dialect of {!Lfm_lang.Markdown} gives them. The shared model of the writer, the print and
    the checks. *)

type layout =
  | Cover  (** Slide 1 when it opens with [#] and at most one paragraph: the title on the accent. *)
  | Content  (** A title and a body: text, lists, a table, a box, stacked. *)
  | Section  (** [#] and at most one paragraph after slide 1: a part opens. *)
  | Two  (** A title and [::: columns] with two columns. *)
  | Picture  (** A title and one image. *)
  | Statement  (** A title and one quote: a box alone, large. *)

type t = {
  n : int;  (** From 1. *)
  line : int;  (** The slide's first line in its file. *)
  layout : layout;
  title : Lfm_lang.Markdown.inline list;  (** [[]] when the slide has none. *)
  title_level : int;  (** The heading level its title came from; 0 without one. *)
  sub : Lfm_lang.Markdown.inline list;  (** A cover's or section's line under the title. *)
  body : Lfm_lang.Markdown.block list;
  notes : Lfm_lang.Markdown.block list;
  quiz : Lfm_lang.Markdown.block option;
      (** The question's task list: at least one answer right ([x]) and one wrong. *)
}

val layouts : layout list
(** In the order of the master's slide layouts: cover, content, section, two, picture, statement. *)

val layout_key : layout -> string
(** [cover], [content], [section], [two], [picture], [statement]. *)

val layout_name : layout -> string
(** PowerPoint's names: Title Slide, Title and Content, Section Header, Two Content, Picture,
    Statement. *)

val layout_type : layout -> string
(** The layout's [type]: title, obj, secHead, twoObj, picTx, objOnly. *)

val is_quiz : Lfm_lang.Markdown.block -> bool
(** A task list whose items are all checkboxes, at least one checked and one not. *)

val answer : Lfm_lang.Markdown.block -> string
(** The letters of the checked items, [B] or [A, C]. *)

val question : t -> Lfm_lang.Markdown.inline list
(** The quiz question: the body's paragraphs joined, else the title. *)
