(** The look of every editable file of a product: the faces, colours and typesetting a concept's
    Look decides, on a quiet base for what it leaves open; the colour maths its checks need; the
    theme laid out on a paper with real faces; and the DrawingML theme part Word and PowerPoint
    read, so a set's documents and decks match. *)

type t = {
  text : string;  (** Font families the concept names. *)
  heading : string;
  base : float;  (** Body size in pt. *)
  leading : float;  (** Body line height as a multiple of the size. *)
  ratio : float;  (** Heading scale. *)
  indent : bool;  (** Paragraphs separate by a first-line indent instead of space. *)
  heading_bold : bool;
  heading_accent : bool;  (** Headings take the accent; otherwise the ink. *)
  table : string;  (** [booktabs], [hairline] or [grid]. *)
  ornament : string;  (** The section break glyph. *)
  ink : string;
  muted : string;
  accent : string;
  tint : string;
  stroke : string;  (** Hairlines and table rules. *)
}

val base : t
(** 10.5 pt, leading 1.42, ratio 1.25, booktabs, bold headings, ornament ·, ink #1E1F22, muted
    #5B5F66, stroke #C9CCD1, accent the ink and its 0.92 tint. No faces. *)

val families : t -> string list
(** The families a theme sets, each once, text first; none without a text face. *)

(** {1 Colour} *)

val contrast : string -> string -> float option
(** WCAG 2.1 ratio of two hex colours; [None] when either is not one ({!unreadable} says so). *)

val unreadable : string -> string -> string
(** [unreadable what colour]: the message for a colour that is not one, [what] its name in the Look
    ("The accent"). *)

val tint : string -> float -> string
(** Mixed with white (share 0 the colour, 1 white) as [#RRGGBB]; not six hex digits: [#FFFFFF]. *)

val shade : string -> float -> string
(** Mixed with black; not six hex digits: [#000000]. *)

val hex : string -> string
(** [RRGGBB] as OOXML writes it. *)

val half : float -> float
(** Rounded to half points, as Word and PowerPoint store sizes. *)

val color_problems : t -> string list
(** Ink 7:1 on white, muted and accent 4.5:1 on white, ink 7:1 on the tint: Go's four messages; a
    colour that is not one is a problem of its own. *)

val design_hint : string
(** The fix every theme problem shares. *)

(** {1 The Look section} *)

type look = {
  text_font : string;
  head_font : string;
  accent_color : string;
  paragraphs : string;  (** [spaced] | [indented], or [""] for the base. *)
  tables : string;
  headings : string;
  heading_color : string;
  text_size : float;  (** [0.] for the base. *)
  line_height : float;
  heading_scale : float;
  glyph : string;  (** The ornament, [""] for the base. *)
}

val empty_look : look

type problem = { line : int; message : string; hint : string }

val parse_look : Lfm_concept.Concept.section option -> look * problem list
(** A concept's Look section read line by line ("Label: value", an optional "- " before it), with
    Go's messages; a missing section is the empty look and no problems. *)

val resolve : look -> t
(** The look on {!base}: its faces and accent (with a 0.9 tint), and its typesetting where it
    decides any. *)

(** {1 On a paper} *)

type metrics = {
  theme : t;
  paper : Paper.t;
  small : float;  (** Sizes in pt, each in half points. *)
  h3 : float;
  h2 : float;
  h1 : float;
  title : float;
  line : float;  (** The design's body line, pt, in half points. *)
  head_line : float;  (** Heading line factor. *)
  unit : float;  (** Spacing unit: a quarter line. *)
  margin : float;  (** Side margins in mm: about 72 characters, clamped to 19–40, in half mm. *)
  top : float;
  bottom : float;
  header : float;  (** Header and footer distance from the edge, mm. *)
  text_width : float;  (** mm. *)
  measure : float;  (** Characters a body line holds. *)
  print_line : float;
      (** The print's body line: the design line or the text face's Word single line at the base
          size, whichever is taller. *)
  print_head_factor : float;
}

val layout : t -> Paper.t -> text:Sfnt.face option -> heading:Sfnt.face option -> metrics
(** The theme laid out with the regular faces of its families (without one: half an em a character
    and a 1.2 line). *)

val measure_problems : metrics -> string list
(** A measure outside 45 to 90 characters. *)

(** {1 DrawingML} *)

val drawingml : t -> string
(** The [theme1.xml] part: the palette as six accents, the two families, plain fill, line and effect
    styles. *)
