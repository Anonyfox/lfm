(** [layout.contrast]: text below the WCAG minimum on the ground painted under it, at each screen in
    both schemes. *)

type contrast = {
  ratio : float;
      (** Its text's lowest ratio on that screen, against the ground painted under it. *)
  said : unit -> string;
      (** The colours, as a finding names them ([#777777 on #ffffff]); built only when said. *)
  need : float;  (** WCAG's minimum for its size and weight: 4.5, or 3 for large text. *)
  variant : Styles.variant;
  flat : bool;  (** The ground is a flat colour, not an image or gradient. *)
}

val contrast_of : Ctx.t -> int -> Styles.variant -> contrast option
(** The element's text at its lowest ratio on that screen; [None] for an element without legible
    text of its own there. Measured for the whole page on the first call: for tools, not checks. *)

val low_contrast : (int * contrast) list Ctx.Fact.t
(** Those that miss the minimum, lowest ratio first. *)

val contrast_check : Check.t
