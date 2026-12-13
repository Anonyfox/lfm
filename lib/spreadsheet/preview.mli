(** An edition's sheets as the apps show them (rewrite/spreadsheet.md 7, Go's html.go): a grid with
    column letters and row numbers, every cell computed and formatted as the edition's money, date
    and percent formats show it, the workbook's styles and highlights (the first rule that holds
    colours a cell, as Excel ranks them), charts drawn as SVG where the file anchors them. The
    preview lfm dev shows and the listing images are laid out from it, so both show the real cells.
    Never published. *)

val css : Xlsx.palette -> string
(** The grid's styles in the workbook's palette. *)

val row_px : int
(** A row's height in CSS pixels. *)

type grid = { html : string; width : int; height : int }
(** A sheet as HTML and the size it lays out at, in CSS pixels. *)

val sheet : ?max_rows:int -> Xlsx.palette -> Fill.t -> Layout.sheet -> grid
(** One sheet: a table's filled rows and three empty ones after them (its prepared rows at most),
    other sheets to their last cell, at most [max_rows] rows (default 60); charts where they are
    anchored, the grid grown to hold them. *)

val rows : Fill.t -> Layout.sheet -> int
(** The rows a sheet shows: a table's filled rows and three empty ones after them (its prepared rows
    at most), other sheets to their last cell. *)

val show : Fill.t -> Layout.spec -> Value.t -> string
(** A cell's value as the edition shows it: money and dates in its formats, percents, numbers in the
    General format, text as it is. *)

val page : title:string -> Xlsx.palette -> Fill.t -> string
(** The whole edition as one page with a tab per sheet (hidden ones dimmed), the first shown until
    another is picked: what lfm dev serves. *)

val series : Fill.t -> Layout.sheet -> Layout.chart -> (string * float * int) list
(** A chart's points: each label with its value and its row in the range (which picks a slice's
    colour), rows without a number or with zero left out. *)
