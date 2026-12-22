(** The style model as checks read it: each element's resolved CSS values and layout box, at every
    viewport in light and dark, from Blitz (6.5, section 13). Properties are a closed type, so a
    rule names [Color], never a string, and the engine asks for exactly these. *)

type prop =
  | Display
  | Visibility
  | Opacity
  | Position
  | Z_index
  | Color
  | Background_color
  | Background_image
  | Background_clip
  | Background_size
  | Background_repeat
  | Font_family
  | Font_size
  | Font_weight
  | Font_style
  | Letter_spacing
  | Text_transform
  | Text_align
  | Text_shadow
  | Box_shadow
  | Border_radius_top_left
  | Border_radius_bottom_right
  | Border_left_width
  | Border_left_style
  | Border_left_color
  | Border_top_width
  | Border_right_width
  | Border_bottom_width
  | Backdrop_filter
  | Filter
  | Transform
  | Clip_path
  | Overflow_x
  | Overflow_y
  | Animation_name
  | Animation_duration
  | Animation_iteration_count
  | Transition_property
  | Transition_duration
  | Text_fill_color
  | Mask_image
  | Scroll_behavior
  | Fill
  | Stroke
  | Padding_left
  | Mask_size
  | Mask_repeat
  | Content
  | Top
  | Bottom
  | Mix_blend_mode
  | Padding_top
  | Padding_bottom
  | Color_scheme
  | Grid_template_columns
  | Grid_template_rows
  | Text_decoration_line
  | Object_fit
  | Will_change

val names : string list
(** The CSS names of every [prop], in order: what the engine is asked for. *)

val props : prop list
val name : prop -> string

type viewport = Phone | Tablet | Desktop

type variant =
  | Screen of { viewport : viewport; dark : bool }
  | Reduced  (** The phone in light, asking for reduced motion: styled for no other screen. *)

val dark : variant -> bool

val size : variant -> int * int
(** The viewport's width and height: 390×844, 768×1024, 1440×900. *)

val all : variant list
(** The six without reduced motion. *)

val phone : variant

val variants : Ctx.t -> variant list
(** What the page is seen as, each {!layout} once: those of {!all} that can differ on screens; on
    paper, the paper alone. *)

val layout : Ctx.t -> variant -> int
(** Which layout the variant shows, below 8: variants with the same one are the same page. *)

val variant_index : variant -> int
(** The engine's index of the variant: phone, tablet and desktop in light (0 to 2), in dark (3 to
    5), the phone with reduced motion (6). *)

val reduced : variant
(** The phone in light, asking for reduced motion. *)

val get : Ctx.t -> variant -> int -> prop -> string
(** The element's resolved value; [""] when it is not rendered in that variant, or the page has no
    styles. *)

val row : Ctx.t -> variant -> int -> int
(** The element's distinct style in this variant, [-1] when not rendered or without styles: the same
    row means the same values. *)

val by_row : Ctx.t -> bool Lfm_base.Ints.Tbl.t -> variant -> int -> (unit -> bool) -> bool
(** A test of the element's values alone, made once per distinct style and kept in the table; false
    when not rendered. *)

val rendered : Ctx.t -> variant -> int -> bool
(** The element has a box in this variant. Without styles, every element counts as rendered. *)

val box : Ctx.t -> variant -> int -> float * float * float * float
(** x, y, width, height of the border box where it shows, from the page's top left: transforms
    applied, an inline element's line fragments joined ({!Lfm_native.Style.box}); zeros without
    styles. *)

val box_y : Ctx.t -> variant -> int -> float

val box_h : Ctx.t -> variant -> int -> float
(** The y and height of {!box}, without the tuple: for loops over every element. *)

val covers : Ctx.t -> variant -> int -> float -> float -> bool
(** The point lies in {!box}, edges included; nothing allocated. *)

val paint : Ctx.t -> variant -> int -> int
(** The element's place in paint order ({!Lfm_native.Style.paint}); [-1] without styles. *)

val texts : Ctx.t -> variant -> Lfm_native.Style.text array
(** Each inline root's text as laid out in this variant: its lines and runs
    ({!Lfm_native.Style.text}); none without styles. *)

val scale : Ctx.t -> variant -> int -> float
(** How much the element's own units are scaled on the page ({!Lfm_native.Style.scale}): a font size
    times it is the size text renders at. 1 without styles. *)

val animation : Ctx.t -> string -> Lfm_native.Style.animation option
(** An [@keyframes] animation the page runs, by name. *)

val faces : Ctx.t -> Lfm_native.Style.face list
(** The page's [@font-face] rules as the browser parsed them. *)

val base : Ctx.t -> string option
(** The URL the page was styled at: [@font-face] sources are resolved against it. *)

val custom : Ctx.t -> (string * string) list
(** The custom properties the root and body hold, in any variant: a theme's tokens. *)

val available : Ctx.t -> bool
(** The page was styled: rules that need styles say nothing without them. *)

val script : Ctx.t -> Lfm_native.Style.script option
(** The page loaded with its scripts run (6.5, tier 3); [None] without scripts or styles. *)

val hover_lifted : Ctx.t -> int * int option
(** How many elements [:hover] rules move up, and the first of them. *)

type pseudo = Lfm_native.Style.pseudo = Before | After

val pseudo_rendered : Ctx.t -> variant -> int -> pseudo -> bool
(** The element's [::before] or [::after] has a box in this variant. Without styles, none has. *)

val pseudo_get : Ctx.t -> variant -> int -> pseudo -> prop -> string
(** A resolved value of the element's pseudo-element; [""] when it has none in that variant. *)

val pseudo_box : Ctx.t -> variant -> int -> pseudo -> float * float * float * float
(** The pseudo-element's border box, as {!box}. *)
