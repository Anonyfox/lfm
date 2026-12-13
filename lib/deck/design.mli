(** A deck's design on its 960 × 540 pt slide (rewrite/deck.md 5, Go's newDesign): the sizes the
    Look gives, the boxes every layout places, and the notes page on a paper. Points throughout. The
    writer, the print and the fit share it, so they cannot disagree. *)

type box = { x : float; y : float; w : float; h : float }

type t = {
  theme : Lfm_office.Theme.t;
  body : float;  (** Body text: Half(clamp(base × 2.2, 20, 26)). *)
  small : float;  (** Half(max(14, body × 0.75)). *)
  head : float;  (** A slide's title: Half(clamp(body × ratio², body + 8, 40)). *)
  cover : float;  (** The cover's title: Half(clamp(head × 1.45, head + 8, 60)). *)
  section : float;  (** A section's title: Half(cover × 0.85). *)
  sub : float;  (** Half(body × 1.1). *)
  quote : float;  (** A statement: Half(body × 1.3). *)
  table : float;  (** Table text: Half(body × 0.8). *)
  notes : float;  (** 12. *)
  number : float;  (** The slide number: max(11, small × 0.75). *)
  pad : float;  (** PowerPoint's inset, 7.2 pt. *)
  line : float;
      (** Body line factor: the taller of PowerPoint's single line (1.2) and the text face's
          typographic line, as Keynote and LibreOffice set it. *)
  head_line : float;  (** Title line factor: the same for the heading face, at 90 %. *)
  title_box : box;  (** Two title lines tall, anchored at its foot. *)
  bar : box;  (** The accent bar under a title. *)
  body_box : box;
  left : box;
  right : box;
  cover_title : box;
  cover_sub : box;
  cover_bar : box;
  section_title : box;
  section_sub : box;
  section_bar : box;
  statement : box;
  number_box : box;
}

val width : float
(** 960 *)

val height : float
(** 540 *)

val make :
  Lfm_office.Theme.t -> text:Lfm_office.Sfnt.face option -> heading:Lfm_office.Sfnt.face option -> t

val indent : float -> float
(** A list level's indent at a size: round(size × 1.15). *)

val picture : t -> px:int -> py:int -> box
(** An image's aspect fitted into the body box (by width, else by height), centred both ways. *)

type notes_page = { page_w : float; page_h : float; image : box; text : box }

val notes_page : Lfm_office.Paper.t -> notes_page
(** A notes page: the slide's image at the top, 54 pt margins, the notes 24 pt below it. *)
