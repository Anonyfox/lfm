(** The printable's own checks (rewrite/printable.md 6), engine checks on a printed document
    ({!Lfm_check.Page.paper}): overflow and the safe margin, text, lines, images, fonts, the paper
    used and the page concept's look. Its rules share their detectors with the page's. *)

val px_per_mm : float

val min_text_pt : digital:bool -> float
(** The smallest text that prints legibly: 10 pt on paper, 12 pt on the tablet. *)

val min_line_pt : float
(** The thinnest line printers keep: 0.5 pt. *)

val props : string list
(** What the style engine reads for a printed document: the page's properties first, so the page's
    checks read it as a page, then the printable's own. *)

val checks : Lfm_check.Check.t list

val engine : Lfm_check.Engine.t
(** Every check that holds on paper: the page's ({!Lfm_check.Catalogue.on_paper}) and {!checks}. *)
