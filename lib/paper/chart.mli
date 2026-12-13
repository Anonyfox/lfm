(** Charts drawn from a paper's data (rewrite/paper.md 5): the spec of a ```chart block, the chart
    as HTML (marks in an inline SVG, every label HTML text over it, since the painter outlines SVG
    text), the design findings, and the statistics the marks rest on. Nature's figure guide sets the
    sizes (text 7–9 pt, lines 0.5–1 pt), Wong (2011) the colours, Weissgerber et al. (2015) the
    findings on small samples. Same spec and data, same bytes. *)

(** {1 The spec} *)

type kind = Bar | Dot | Box | Line | Scatter | Histogram | Heatmap
type scale = Linear | Log
type orientation = Vertical | Horizontal
type error_kind = Sd | Se | Ci95

type spec = {
  kind : kind;
  data : string;  (** The CSV, relative to the paper's folder. *)
  x : string option;  (** Columns: categories or positions along x. *)
  y : string option;  (** The measured values (bar, dot, box, line, scatter), a heatmap's rows. *)
  group : string option;  (** A series per value, each its colour. *)
  value : string option;  (** A heatmap's cell values. *)
  error : string option;  (** Half-widths of the error bars. *)
  lower : string option;  (** Or their ends. *)
  upper : string option;
  error_kind : error_kind option;
      (** What the bars show; with raw data and no error column, lfm computes them. *)
  fit : bool;  (** A least-squares line per series (scatter, line). *)
  bins : int option;  (** A histogram's bin count; Freedman–Diaconis without. *)
  x_label : string;  (** [""] for none; units in parentheses or brackets. *)
  y_label : string;
  width : float;  (** Share of the text width, 0.2 to 1. *)
  ratio : float;  (** Height over width, 0.2 to 2. *)
  scale : scale;  (** Of the value axis. *)
  orientation : orientation;  (** Bar, dot and box: [Horizontal] lays categories down the side. *)
  lines : (string * int) list;  (** Each key given and its line in the block, from 1. *)
}

type problem = { line : int; column : int; message : string; fix : string }
(** In the block's text, from 1. *)

val parse : string -> spec option * problem list
(** The block's text: one [key: value] a line, blank lines and [#] comments skipped. Keys: [type]
    (bar, dot, box, line, scatter, histogram, heatmap), [data], [x], [y], [group], [value], [error]
    or [lower] and [upper], [error-kind] (sd, se, ci95), [fit] (none, linear), [bins], [x-label],
    [y-label], [size] (width share and height ratio: [0.8 0.5] or [80% 0.5]), [scale] (linear, log),
    [orientation] (vertical, horizontal). Problems: unknown or repeated keys, bad values, a title
    (captions carry titles), a pie or 3D chart, the columns a type needs. [None] without a type or
    data. *)

(** {1 Findings} *)

type where =
  | Spec of int  (** A line of the block. *)
  | Data of int * int  (** A line and column of the data file. *)

type finding = {
  rule : [ `Figures | `Design ];  (** [paper.figures] (an error) or [paper.design] (a warning). *)
  where : where;
  message : string;
  fix : string;
}

val check : spec -> Csv.t -> finding list
(** The chart against its data. Figures: a named column the file lacks; a cell that is no number
    where the chart needs numbers. Design: a numeric axis without a label, or whose label has no
    unit in parentheses or brackets and is no count or ratio; more than 8 groups; bars for raw
    samples under 10 values a group; error bars without [error-kind]; a log scale over values at or
    below zero. *)

(** {1 Drawing} *)

val render : ?theme:Lfm_office.Theme.t -> lang:string -> width:float -> spec -> Csv.t -> string
(** The chart as a [div] of fixed size ([width] CSS px times the spec's share, the height by its
    ratio), holding an [svg] of the marks (axes, ticks at {!ticks}, faint grid, then the kind's
    marks) and the labels absolutely positioned over it: tick labels at 7 pt, axis labels and the
    legend at 8 pt, in the theme's text family (sans-serif without one), its ink, muted and stroke
    colours (default {!Lfm_office.Theme.base}); numbers as [lang] writes them. Rows without the
    numbers a mark needs are left out; a column the data lacks draws an empty frame. *)

(** {1 Numbers and statistics} *)

val ticks : ?count:int -> float -> float -> float * float * float list
(** Ticks at "nice" values (1, 2 or 5 times a power of ten) covering the range, about [count]
    (default 5) of them: the extended range and the ticks. *)

val log_ticks : float -> float -> float * float * float list
(** Powers of ten covering a positive range, with 2 and 5 between when it spans under two decades.
*)

val format : ?group:bool -> lang:string -> decimals:int -> float -> string
(** A number as the language writes it: its decimal mark (the comma in most of Europe), digit groups
    (a comma from 1,000 in English; a narrow space from 10 000 elsewhere; [’] in Swiss German; none
    with [~group:false]), and the minus sign U+2212. *)

type box = {
  n : int;
  q1 : float;
  median : float;
  q3 : float;
  low : float;  (** Whisker ends: the most extreme values within 1.5 IQR of the box. *)
  high : float;
  outliers : float list;  (** Ascending. *)
}

val box : float list -> box option
(** Tukey's box plot; quartiles by linear interpolation (R's type 7); [None] for no values. *)

val fit : (float * float) list -> (float * float) option
(** Least squares: slope and intercept; [None] under two distinct x. *)

val bins : float list -> float * float * int
(** Freedman–Diaconis bins (Sturges when the IQR is zero), the width rounded up to 1, 2, 2.5 or 5
    times a power of ten: first edge, width, count. *)

val interval : error_kind -> float list -> float option
(** The half-width of an error bar over raw values: standard deviation, standard error, or the 95%
    confidence interval of the mean (Student's t); [None] under two values. *)

val wong : string list
(** Wong's eight colours, in his order. *)

val sequential : float -> string
(** A point from 0 to 1 on viridis, perceptually even and readable in grey. *)
