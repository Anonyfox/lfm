(** Image dimensions from the files lfm ships (6.4, an automatic repair shown in the compile
    report): an [<img>] with neither [width] nor [height] gets the pixel size of the file it shows
    at 1x (for density candidates, the [1x] one or [src]), so the browser reserves its space before
    it loads.

    Only where the attributes change nothing the page lays out: the image is a raster file that
    ships (not SVG, not remote, not embedded), its [srcset] has no width descriptors (those size it
    by [sizes]), and at every screen size and scheme it shows in, either author CSS sets both
    [width] and [height] (the attributes then only give its aspect ratio), or neither, with no
    minimum or maximum size, and it renders at exactly that 1x size. CSS that sizes one axis alone
    leaves it as written. Images in templates are left alone. *)

type t
(** The images to size, by their place among the page's images (templates left out). *)

val none : t

val props : string list
(** The CSS properties {!decide} reads: the style engine is asked for them after
    {!Lfm_check.Styles.names}. *)

val decide :
  ?held:int list -> shipped:(string -> Lfm_check.Page.shipped option) -> Lfm_check.Ctx.t -> t
(** From the page as styled; [shipped] gives each file's pixels by its absolute URL. The images at
    the places in [held] ({!Lfm_html.Html.held}) ship as written, so none of them is sized. *)

val unsized : Lfm_html.Html.node list -> bool
(** The tree has an image {!decide} may size: one with neither attribute, outside templates. A page
    without one need not be read for it. *)

val apply : t -> Lfm_html.Html.node list -> Lfm_html.Html.node list
(** The tree with the dimensions written; any tree of the same page, as {!Hints.apply}. *)

val count : t -> int
(** Images sized. *)
