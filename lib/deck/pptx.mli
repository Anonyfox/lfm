(** The .pptx writer (rewrite/deck.md 6): one deck in one language as PresentationML whose look
    lives in a slide master, six layouts and the shared DrawingML theme, every slide with its notes
    page, the theme's faces embedded as EOT. Every part is written in ECMA-376 schema order as it is
    made; the shapes stand in exactly {!Design}'s boxes. Deterministic: the same input is the same
    bytes. *)

type embedded
(** The faces of a set's families as EOT, deflated once for every deck of a compile, and the faces
    themselves for the marks they draw. Immutable: domains share it. *)

val embed : Lfm_office.Fonts.t -> families:string list -> embedded
(** Each family's regular, bold, italic and bold italic face (the first of each slot); those that
    allow embedding as {!Lfm_office.Eot} parts, deflated in one call. *)

val unembedded : embedded -> (string * string) list
(** The face files that could not become EOT, each with why. *)

val answer_label : string -> string
(** "Answer" in a language: the notes' last line of a quiz slide, [Answer: B]. English, German,
    French, Spanish, Italian, Dutch, Portuguese and Polish; English otherwise. *)

val write :
  ctx:Slide_html.ctx ->
  embedded:embedded ->
  geometry:Fit.t ->
  paper:Lfm_office.Paper.t ->
  lang:string ->
  title:string ->
  product:string ->
  seller:string ->
  Slide.t list ->
  string
(** The .pptx bytes of a deck: presentation, master, layouts, slides, notes master and a notes page
    for every slide (on [paper]), both themes, the embedded faces, the pictures the context holds by
    source (a source it lacks is left out), core and app properties ([title], [product] the subject,
    [seller] the author and company). A content slide that mixes text with tables, boxes or pictures
    places each piece where the slides print set it: [geometry] is {!Fit.layout} of the same slides
    in the same context. A quiz's answers are lettered on the slide (A., B., …) and named on its
    notes page. Text boxes of such a slide carry their sizes and bullets, so no app falls back to
    its own. Links in text, table cells and notes are kept. *)

val check : rule:Lfm_base.Rule.t -> file:string -> string -> Lfm_base.Diagnostic.t list
(** [check ~rule ~file bytes]: {!Lfm_office.Package_check} for PowerPoint (schemas, content types,
    relationships, ZIP entries), then the deck's references: the presentation's master, notes master
    and slides of the right kind, slide ids unique from 256, every slide on a layout of a listed
    master with a notes page that points back, every master's layout ids resolving, and every
    embedded face an EOT part. Empty when PowerPoint opens it without repair. *)
