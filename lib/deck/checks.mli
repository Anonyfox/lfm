(** The checks on a deck's source (rewrite/deck.md 9): what a slide shows and how sharp, the pace,
    the notes and the quiz, sample content, translations, the characters its faces draw, and the
    theme. Whether text fits its box is the print's to measure (Fit), not these. *)

val design :
  Source.t ->
  design:Design.t ->
  pictures:(string, Lfm_office.Images.picture) Hashtbl.t ->
  Lfm_base.Diagnostic.t list
(** [deck.design]: a slide count other than planned, slides without a title, over 60 words or over
    seven points, tables over six columns or eight rows, pictures without a description or under 144
    pixels per inch in the box they are fitted into (the fix names the width that reaches it: 1680
    pixels for a full-width picture), less than half a minute a slide. *)

val content : Source.t -> Lfm_base.Diagnostic.t list
(** [deck.content]: filler, shouting, emoji and game-show brand names in any text, notes included; a
    question with more than six answers; with planned minutes, slides without notes and notes that
    carry less than a fifth of the time at 130 words a minute. *)

val trademark : string -> string option
(** The first game-show or quiz brand in a text, as written: Go's list, matched without regard to
    case between word boundaries. *)

val translations : Source.t list -> Lfm_base.Diagnostic.t list
(** [deck.content]: each deck held to the same deck of the first language (by name) that has it:
    another slide count, else the first slide whose layout differs. At the later deck's line 1. *)

val coverage :
  Source.t ->
  text:Lfm_office.Sfnt.face option ->
  heading:Lfm_office.Sfnt.face option ->
  Lfm_base.Diagnostic.t list
(** [deck.faces]: each character a family does not draw, once, at the last line it is on. Titles,
    headings and table heads read in the heading family when the Look names one; everything else,
    notes included, in the text family. *)

val theme : Lfm_office.Theme.t -> concept:string -> line:int -> Lfm_base.Diagnostic.t list
(** [deck.theme] errors at the concept's Look: ink and muted colours, and the accent once, as the
    background of the cover's white title. *)
