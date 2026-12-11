(** PDFs of laid-out documents (design 6.6, see native/rust/src/pdf.rs): each document, a
    printable's edition, laid out in the print media type at its paper's size, every top-level
    section a page, written by Krilla (tagged, fonts subset and embedded, title, language, author,
    outline, links to [#id] as links to their page) and proven: hayro renders the written bytes and
    each page is compared with Blitz's own painting of it. *)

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
