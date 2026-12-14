(** The images a visitor sees on a page, gathered one way for every check that holds them to the
    concept's Imagery table (concept.fidelity counts them, images.generated judges each): shown
    [img] and [video] (by source or poster), top-level inline drawings, CSS background images, and
    the share image. *)

type image = {
  key : string;  (** What makes it distinct: its address, or the element for an inline drawing. *)
  src : string option;  (** The file it loads, as written. *)
  el : int option;  (** The element that shows it; [None] for the share image. *)
}

val shown : Ctx.t -> image list * int
(** The distinct images in document order (the share image first), and the number of canvases. *)

val words : Ctx.t -> image -> string list
(** What names it, lowercased words: its file name, its alternative text, its title and its figure's
    caption. *)

val described : Ctx.t -> image -> string
(** What a reader is told it shows: its alternative text (an [img]'s [alt], a video's [aria-label])
    and its figure's caption, joined. *)
