(** A document's print (spec/document.md 7.3): the document as HTML that mirrors its [.docx] line
    for line (the same paper, margins, styles, spacing, breaks and running text), laid out by Blitz
    with the theme's real faces and cut into pages by the paginator. It is the shipped PDF and the
    proof that a document prints on the pages its front matter plans. *)

val html :
  metrics:Lfm_office.Theme.metrics ->
  fonts:Lfm_office.Fonts.t ->
  pictures:(string, Lfm_office.Images.picture) Hashtbl.t ->
  ?preview:bool ->
  Source.t ->
  string
(** The document as print HTML: every face of the text and heading families as an [@font-face],
    faces and pictures linked as {!print} serves them, the body one top-level [<section>] per page
    break (each starts a page). A heading inside a box prints as a quote paragraph, as the [.docx]
    sets it; pictures are sized to their container. [preview] (default false): the page [lfm dev]
    shows, which stands alone, with faces and pictures inline and fields marked yellow as Word shows
    them; shipped PDFs show the finished look. The same arguments give the same string. *)

val print :
  metrics:Lfm_office.Theme.metrics ->
  fonts:Lfm_office.Fonts.t ->
  pictures:(string, Lfm_office.Images.picture) Hashtbl.t ->
  dir:string ->
  product:string ->
  seller:string ->
  Source.t ->
  (Lfm_native.Print.book, string) result
(** The PDF of {!html} on the metrics' paper, with half a millimetre less measure than Word (where a
    line ends within a point of the margin Word wraps), the header top left and the footer bottom
    right at the metrics' distance from the edge, none on a cover page. [dir] is the deliverable's
    folder; [product] titles the PDF when the document has no title; [seller] is its author. *)

val check : Source.t -> paper:Lfm_office.Paper.t -> pages:int -> string option
(** Go's page-count finding when the document plans its pages and prints on another count:
    ["prints on 2 pages; its front matter plans 1."]. The caller names the document and edition. *)
