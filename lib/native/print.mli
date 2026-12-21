(** PDFs of laid-out documents (design 6.6, see native/rust/src/pdf.rs): each document, a
    printable's edition, laid out in the print media type at its paper's size, every top-level
    section a page, written by Krilla (tagged, fonts subset and embedded, title, language, author,
    outline, links to [#id] as links to their page) and proven: hayro renders the written bytes and
    each page is compared with Blitz's own painting of it. *)

type margins = { top : float; bottom : float; inner : float; outer : float }
(** A book's margins in points. [inner] is at the binding: left on right-hand (odd) pages of a
    paperback, right on left-hand pages; on screen there is no binding and [inner] is the left
    margin of every page (pass [inner = outer] for symmetric margins). *)

type book = {
  pdf : string;
  pages : int;
  starts : (string * int) list;
      (** Each top-level section with an id, and the number of its first page (from 1): what a
          contents page shows. *)
  unlinked : string list;  (** Links to #id the PDF found no place for, by id. *)
}

type running = {
  header : string;  (** [{page}] and [{pages}] are filled in; [""] for none. *)
  footer : string;
  size : float;  (** Points. *)
  color : int * int * int;
  distance : float;  (** Points from the paper's edge to the header's top and the footer's foot. *)
  bare_first : bool;  (** The first page carries neither: a cover. *)
}
(** A document's running text (spec/document.md 7.3): the header at the left of the top margin, the
    footer at the right of the bottom one, in the body's font. *)

val book :
  ?running:running ->
  ?even:string * string ->
  ?mirror:bool ->
  ?columns:int ->
  ?column_gap:float ->
  ?footnotes:bool ->
  ?floats:bool ->
  ?line_numbers:int ->
  ?files:(string * string) list ->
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
    read from it, and from nowhere else. [files] are lfm's own files of the book, by their path in
    the folder (fonts it ships, say): served from memory, ahead of the folder's, so [html] links
    them rather than inlining them as [data:] URLs, which the CSS parser would crawl through.
    [author]: [""] for none.

    [`Screen]: page numbers centred in the bottom margin, an outline of the sections with an [h1],
    links to [#id] opening their page. [`Paperback]: mirrored margins, numbers in the outer corner,
    sections with class [chapter] open on a right-hand page (after a blank page when needed), an
    even page count, and a plain PDF (no outline, no link annotations). [numbers]: whether pages
    carry numbers; blank pages and the first page of a section with class [nonumber] (a title page)
    never do. Numbers count from the first page. The PDF is tagged and carries title, author and
    language. Calling it twice gives the same pages when the contents page keeps its length, so a
    contents page can be filled from [starts] of a first call.

    The paper's page (spec/paper.md 5), each part off unless asked for, every page still painted
    through the same replay (tags, links, text):
    - [running]'s text fills [{section}] with the last [h1] begun on the page or before it; [even]:
      the header and footer of even pages; [mirror]: both at the outer edge.
    - [columns] (1 or 2): the body at column width, [column_gap] points apart (default 18); elements
      of class [span] (title block, abstract, wide figures) laid out at the full width and placed at
      a page's top; the last page's columns balanced.
    - [footnotes]: each [aside.footnote] leaves the flow and is set at the foot of the column
      holding its first reference ([a.fnref] linking to it), under a short rule; a note longer than
      the space left goes on at the next page's foot.
    - [floats]: each [.float] leaves the flow and is placed, in order, at the top of a column (of
      the page with [span]) on or after the page of its reference ([data-ref], the referencing
      element's id; its own place in the source without one); one taller than the column stands
      alone.
    - [line_numbers]: every that many lines numbered in the margin (left of the left column, right
      of the right one), as artifacts: a review copy. *)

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
