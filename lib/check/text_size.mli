(** Text size, judged once for every medium: the size text renders at is its font size through every
    transform; pages hold it to screen pixels ([layout.small-text]), printables to printed points
    ([printable.text-size]). *)

val under : min:float -> float -> bool
(** Smaller than [min], past the noise of unit conversion (13.333 px is 10 pt). *)

val shown : float -> string
(** A size cut, never rounded, to a tenth: 8.96 reads 8.9, under a limit of 9. *)
