(** The paper's math (paper.md 5): each formula laid out by RaTeX (KaTeX's layout) and drawn as a
    self-contained SVG, with its MathML from pulldown-latex for the HTML version
    (native/rust/src/math.rs). The SVG holds no text: glyphs are outlines from the KaTeX fonts
    (native/rust/assets/katex), all glyphs of one colour in one path, rules are rects. Blitz paints
    inline SVG on screen and in the PDF alike, so the PDF proof holds. Ink in the default colour is
    [currentColor]; [\color] keeps its own. The same formula at the same size is the same bytes. *)

type rendered = {
  svg : string;
      (** [<svg width=… height=… viewBox=…>] in CSS px: the formula's box, grown to its ink where
          glyphs reach past it (an integral sign, a tall delimiter), so nothing is clipped. *)
  width : float;  (** the SVG's width, px *)
  height : float;  (** px of the SVG above the baseline *)
  depth : float;
      (** px of the SVG below the baseline: set it with [vertical-align: -depth px] to sit on the
          line *)
  mathml : string;
      (** [<math xmlns=… display="block"|"inline">]; a [\tag{3}] follows the formula as [(3)] *)
}

val attribution : string
(** The credit the KaTeX fonts' licence asks for, in one line (native/rust/assets/katex/SOURCES.md).
*)

val layout : size:float -> display:bool -> string -> (rendered, string) result
(** [layout ~size ~display tex]: one formula at [size] px per em, display style when [display] (else
    text style, as inline math). [Error] names the problem in the formula and where it stopped
    ([Undefined control sequence: \foo, at character 5 of the formula]), or a glyph the fonts lack,
    or a construct MathML cannot carry; or says the engine failed. *)

val layout_all :
  size:float -> (bool * string) list -> ((rendered, string) result list, string) result
(** Many formulas in one call, each [(display, tex)], answered in order and laid out in parallel;
    the outer [Error] only when the engine itself failed. *)
