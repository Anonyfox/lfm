(** [lfm tools shot] (rewrite/tools.md): screenshots without a browser, from lfm's painter
    ({!Lfm_native.Paint}). *)

type width = { label : string; w : int; h : int }

val phone : width
val tablet : width
val desktop : width

val parse_widths : string -> (width list, string) result
(** ["phone,1280"]: phone, tablet and desktop by name, or pixels from 200 to 3840 with the height of
    the nearest screen. [Error] says what is wrong, for a usage finding. *)

val is_pdf : string -> bool
(** A local file named [.pdf]: shot paints its pages instead of a page. *)

val run :
  par:Lfm_par.t ->
  ?origin:string ->
  ?base:string ->
  ?widths:width list ->
  ?scroll:bool ->
  ?dark:bool ->
  ?reduced:bool ->
  ?scripts:bool ->
  ?scale:float ->
  ?out:string ->
  string ->
  Tool.t
(** The full page at each width (phone at 2×, others at 1× unless [scale]), or with [scroll] a JPEG
    every half screen. [out]: a folder ([<width>.png], each page of a folder under its own path),
    one image file (its extension picks PNG, JPEG or WebP), or [-] for one image on stdout. Pages
    taller than the format holds, and what lfm's engine does not draw exactly yet, are [tools.shot]
    warnings. A PDF ({!is_pdf}): every page as hayro renders it, at 96 dpi times [scale], into a
    folder as [page-01.png] and on, or into one file when it has one page. *)
