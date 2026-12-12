(** PDFs of laid-out documents (design 6.6, see native/rust/src/pdf.rs): each document, a
    printable's edition, laid out in the print media type at its paper's size, every top-level
    section a page, written by Krilla (tagged, fonts subset and embedded, title, language, author,
    outline, links to [#id] as links to their page) and proven: hayro renders the written bytes and
    each page is compared with Blitz's own painting of it. *)

type margins = { top : float; bottom : float; inner : float; outer : float }
(** A book's margins in points. [inner] is at the binding: left on right-hand (odd) pages of a
    paperback, right on left-hand pages; on screen there is no binding and [inner] is the left
    margin of every page (pass [inner = outer] for symmetric margins). *)

type x1a = {
  pdf : string option;  (** [None] when it failed a check: [problems] say which. *)
  problems : string list;
      (** Why it was not written: each a rule of PDF/X-1a:2001 or IngramSpark's that lfm's own
          checks found broken, in words. *)
  notes : string list;
      (** What printing in gray without transparency changed, in words: warnings for the author. *)
}
(** IngramSpark's paperback interior (see native/rust/src/x1a.rs): the paperback's pages replayed in
    gray, DeviceGray from each colour's luminance (black is 100 % K), transparency and blend modes
    flattened over white, written as PDF/X-1a:2001 (PDF 1.3, the SWOP output condition CGATS TR 001
    without an ICC profile, trim box equal to the media box), then read back and checked against
    every rule, and rendered by hayro, which must show only grays. *)

type book = {
  pdf : string;
  pages : int;
  starts : (string * int) list;
      (** Each top-level section with an id, and the number of its first page (from 1): what a
          contents page shows. *)
  unlinked : string list;  (** Links to #id the PDF found no place for, by id. *)
  x1a : x1a option;  (** Asked for with [x1a] and printed as a paperback. *)
}

val book :
  ?x1a:string ->
  html:string ->
  base:string ->
  lang:string ->
  title:string ->
  author:string ->
  size:float * float ->
  margins:margins ->
  profile:[ `Screen | `Paperback ] ->
  numbers:bool ->
  unit ->
  (book, string) Stdlib.result
(** A book's PDF (design 6.6, see native/rust/src/book.rs): [html]'s body is top-level sections,
    laid out in the print media type as one column at the text block's width and cut into pages of
    [size] (width, height in points). Every section starts a page; text flows over pages, never
    cutting a line, an image, a figure, a row or what the CSS keeps whole ([break-inside: avoid]);
    headings stay with what follows; a paragraph leaves at least two lines on each side of a break
    when moving it can. [base] is the book's folder: images, stylesheets and [@font-face] fonts are
    read from it, and from nowhere else. [author]: [""] for none.

    [`Screen]: page numbers centred in the bottom margin, an outline of the sections with an [h1],
    links to [#id] opening their page. [`Paperback]: mirrored margins, numbers in the outer corner,
    sections with class [chapter] open on a right-hand page (after a blank page when needed), an
    even page count, and a plain PDF (no outline, no link annotations). [numbers]: whether pages
    carry numbers; blank pages and the first page of a section with class [nonumber] (a title page)
    never do. Numbers count from the first page. The PDF is tagged and carries title, author and
    language. Calling it twice gives the same pages when the contents page keeps its length, so a
    contents page can be filled from [starts] of a first call.

    [x1a] (a paperback only): IngramSpark's interior too, from the same pages, dated with this ISO
    8601 UTC date (the book's source date: the same book gives the same bytes). *)

type input = {
  html : string;
  base : string;  (** Its URL: relative references resolve against it, among the files. *)
  title : string;
  lang : string;
  author : string;  (** [""] for none. *)
  subject : string;  (** [""] for none: the version, for a printable. *)
  outline : (string * int) list;  (** Bookmarks: each title with the page it opens, from 0. *)
  previews : int list;  (** Pages (from 0) to answer as JPEGs too, at the call's scale. *)
}

type paper = { px : int * int; pt : float * float }
(** The paper as the layout's viewport (CSS px) and as the PDF's page (pt). *)

type printed = {
  pdf : string;
  pages : int;
  proof : float list;
      (** Each page: the share of its area (0 to 1) that the written PDF shows otherwise than the
          layout painted it. *)
  previews : (int * string) list;  (** Each page asked for (from 0) as a JPEG. *)
  unlinked : string list;
      (** Links to #id, and page references, the PDF found no place for, by id: never dropped
          silently. *)
}

type page = { width : int; height : int; image : string }

val pages :
  ?scale:float ->
  ?sheets:bool ->
  format:[ `Png | `Jpeg | `Webp ] ->
  string ->
  (page list * page list, string) Stdlib.result
(** Any PDF's pages as images, as a reader's viewer shows them (hayro), and with [sheets] its
    contact sheets: twelve pages to a sheet at half size, in order, to see a product's pages
    together. [scale]: device pixels per CSS pixel, 96 to the inch (default 1). [Error] when the
    bytes are no PDF lfm reads. *)

val pdf :
  ?preview_scale:float ->
  files:Style.file list ->
  paper:paper ->
  ('k * input) list ->
  (('k * (printed, string) Stdlib.result) list, string) Stdlib.result
(** Every document in one call, printed in parallel. [preview_scale]: device pixels per CSS pixel of
    the page images documents ask for (default 2). *)
