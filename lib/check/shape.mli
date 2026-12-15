(** The shape of a built page as intensity (section 14) and design.machine (section 13) read it:
    each content section's registers, measured at the phone and the desktop from the style model's
    boxes and computed values, and from what the script tier saw move as the page scrolled and what
    one input to each listening element changed. Pages with styles only ({!Styles.available}). *)

val phone : Styles.variant
(** The phone in light. *)

val desktop : Styles.variant
(** The desktop in light. *)

type rect = { x : float; y : float; w : float; h : float }

val coverage : rect -> rect list -> float
(** The share of the frame the rectangles cover, each place counted once (on 8 px cells). *)

val media_box : Ctx.t -> Styles.variant -> int -> rect option
(** The element's box when it is media that shows: an image, video, canvas, embed, outer SVG drawing
    or a background picture, 96 px or more on its short side; icons are smaller. *)

val animations : Ctx.t -> Styles.variant -> int -> (string * float) list
(** The element's CSS animations that move it or start it hidden, each with how long it runs in all,
    in milliseconds ([infinity]: forever). *)

val label : Ctx.t -> int -> string
(** The element as findings name it: its tag and the start of its accessible name. *)

type place =
  | No_media
  | Behind
  | Left
  | Right
  | Above
  | Below
      (** Where a section's largest media sits among its content: under it all, beside it, above or
          below it. *)

type skeleton = {
  columns : int;  (** The most content boxes that share a row. *)
  bleed : bool;  (** The section spans the screen. *)
  overlap : bool;  (** Its content boxes overlap. *)
  measure : int;
      (** How wide its content runs: under 45 % of the screen (0), under 75 % (1), wider. *)
  media : place;
}
(** How a section lays out its content: from the section down while one child shows, then the
    children that show. *)

type registers = {
  frame : rect;  (** The section's box at the desktop. *)
  media : float;  (** The share of it media covers, the lower of phone and desktop. *)
  moments : string list;  (** What moves, each once: animations, playing video, scroll scenes. *)
  interactions : string list;  (** What responds to input, each once. *)
  typography : bool;  (** Display type: 2.5 × the body text, or 1.5 × in a face of its own. *)
  skeleton : skeleton;
  ground : string;  (** What it stands on: its background, or the nearest one around it. *)
  depth : bool;  (** Shadows or translucent layers on boxes of 96 px or more. *)
  detail : bool;  (** An inline drawing, a rule or a repeating texture. *)
}

val measure : Ctx.t -> Sections.t -> registers array
(** Each content section's registers, in order. *)

val registers : Ctx.t -> registers array
(** {!measure} of the page's sections, computed once a page. *)

val first_screen : Ctx.t -> Styles.variant -> float
(** The share of the first screen media covers at the variant's screen. *)

val first_moves : Ctx.t -> bool
(** Something in the phone's first screen moves or responds to input. *)
