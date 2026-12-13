(** The paper as HTML (rewrite/paper.md 5, 7): the print, which {!pdf} lays out with the paginator's
    paper page (title block across the columns, floats, footnotes, running heads), and the web
    version shipped beside the PDF. Both carry the same content: the title block (title, subtitle,
    authors with superscript affiliations, ORCID, the corresponding author's email, date, version),
    abstract and keywords; numbered sections; justified, hyphenated paragraphs; math (outlined SVG
    in print, MathML on the web); figures, charts and booktabs tables with captions per the style;
    footnotes; the reference list; appendices. *)

type layout = {
  paper : Lfm_office.Paper.t;
  columns : int;
  size : float;  (** Body text, pt. *)
  leading : float;  (** Line height as a multiple of [size]. *)
  width : float;  (** The text block, pt. *)
  column : float;  (** One column, pt. *)
  gap : float;  (** Between the columns, pt. *)
  margins : Lfm_native.Print.margins;
  page : float * float;  (** pt *)
  measure : float;  (** Characters a column's line holds. *)
}

val layout :
  Lfm_office.Theme.t ->
  text:Lfm_office.Sfnt.face option ->
  paper:Lfm_office.Paper.t ->
  columns:int ->
  layout
(** A body of 10 to 11 pt (9.5 to 10 in two columns) and one column of about 68 characters between
    margins of at least 54 pt; two columns of the text block between 54 pt margins, 18 pt apart. *)

val math_size : layout -> float
(** The body's size in CSS px: what {!Lfm_native.Math.layout_all} lays formulas out at. *)

val chart_width : layout -> float
(** A column's width in CSS px: what a chart's width share is of in print. *)

val web_width : float
(** The web version's column in CSS px. *)

type input = {
  lang : string;
  style : Lfm_native.Bib.style;
  theme : Lfm_office.Theme.t;
  fonts : Lfm_office.Fonts.t;
  front : Front.t;
  paper : Lfm_lang.Markdown.Paper.t;
  summary : bool;  (** A whitepaper: its abstract is an executive summary. *)
  numbers : Numbering.t;
  cited : Numbering.cited;
  math : (bool * string, Lfm_native.Math.rendered) Hashtbl.t;  (** By (display, tex). *)
  chart : int -> float -> string option;
      (** A chart block's HTML by its line, at a width in CSS px; [None] when it cannot be drawn. *)
  image : string -> string option;  (** A figure's source as the web version's data URL. *)
}

val print : input -> layout -> string
(** The print HTML: one top-level section for the paper and one for the appendices, the faces of the
    text and heading families inline. The same input gives the same string. *)

val web : input -> string
(** The web version: one self-contained page (faces, figures and charts inline), MathML, citations
    linked to their references, DOIs as links, footnotes as a list after the text. *)

val running : input -> Lfm_native.Print.running * (string * string)
(** The running heads: odd pages the section and the page number, even pages the authors and the
    short title; none on the first page. *)

val pdf : input -> layout -> review:bool -> dir:string -> (Lfm_native.Print.book, string) result
(** The PDF of {!print} on the layout's paper: [review] numbers every fifth line in the margin.
    [dir] is the paper's folder, where figures are read from. *)

val authors_short : ?lang:string -> Front.t -> string
(** "Smith", "Smith and Ng", "Smith et al.": the running head's and the download page's line. *)

val width_share : (string * string) list -> float option
(** A figure's [width=] attribute as a share of the column, 0.1 to 1: [80%] or [0.8]. *)
