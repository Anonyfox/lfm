(** Colours as the design rules compare them: OKLab with straight alpha, distances in OKLab (about
    0.02 is a just-noticeable difference) and WCAG 2 contrast ratios. Parses what the style model
    answers ([rgb()], [rgba()], [oklch()], [oklab()]) and what authors write (hex, [hsl()], common
    names). *)

type t = { l : float; a : float; b : float; alpha : float }

val of_srgb : float -> float -> float -> float -> t
(** Gamma-encoded sRGB channels and alpha, each in [0, 1]. *)

val hex : string -> t option
(** [#rgb], [#rgba], [#rrggbb] or [#rrggbbaa], with or without the [#]. *)

val parse : string -> t list
(** Every colour in a CSS value, in order: a gradient's stops, a shadow's colour. Keywords that are
    not colours ([currentcolor], [none]) and functions that are not ([url()], [var()]) are skipped;
    [transparent] is a colour with alpha 0. *)

val to_hex : t -> string
(** [#rrggbb] of the opaque colour, out-of-gamut channels clamped. *)

val warm_light : t -> bool
(** A warm off-white ground: OKLCH L at least 0.88, chroma 0.004 to 0.045, hue 45 to 115 degrees,
    composited on white; a transparent colour never is. *)

val chroma : t -> float

val hue : t -> float
(** OKLCH hue in degrees, from 0 up to 360 (exclusive). *)

val distance : t -> t -> float
(** Euclidean in OKLab, alpha ignored. *)

val over : t -> t -> t
(** [over c backdrop]: [c] composited on an opaque backdrop. *)

val luminance : t -> float
(** WCAG 2 relative luminance of the opaque colour, 0 (black) to 1 (white). *)

val ratio : float -> float -> float
(** WCAG 2 contrast ratio of two relative luminances, 1 to 21. *)

val contrast : t -> t -> float
(** WCAG 2 contrast ratio of two opaque colours, 1 to 21. *)

val white : t
