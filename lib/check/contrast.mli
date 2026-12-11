(** Text contrast, judged once for every medium (WCAG 1.4.3): pages and printables find what is
    painted under the text in their own way (screen frames, paper) and share this judgement, so a
    change to how contrast is judged reaches both. *)

val need : px:float -> bold:bool -> float
(** The ratio the text needs: 3:1 from 24 px, or 18.66 px bold (18 and 14 pt), 4.5:1 below. *)

type verdict = {
  ratio : float;
  ink : Lfm_palette.Color.t;  (** The text as it shows, its opacity composed. *)
  ground : Lfm_palette.Color.t;
      (** What it is judged against: the flat ground, or the worst part of a varied one as a grey.
      *)
  varied : bool;  (** On an image, gradient or other ground that is not one colour. *)
  lighter : bool;  (** Light text on a darker ground. *)
}

val judge :
  fg:Lfm_palette.Color.t ->
  flat:Lfm_palette.Color.t ->
  ?varied:float * float * float ->
  unit ->
  verdict
(** [fg] the text colour with every opacity around it; [flat] the ground as composed colours;
    [varied] the measured luminance under the text at its 10th, 50th and 90th percentile when the
    ground is not flat: the text is then judged against its worst part, the lightest for dark text
    and the darkest for light text. *)
