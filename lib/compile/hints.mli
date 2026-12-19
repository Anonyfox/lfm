(** Image loading hints from where images render (6.5, tier 2): an automatic repair, shown in the
    compile report. An image no screen size shows before scrolling gets [loading="lazy"]; the
    largest image the phone's first screen shows gets [fetchpriority="high"] (when it covers at
    least 100×100 px). What the author wrote stays: an image with a [loading] attribute keeps it,
    and a page where any image has [fetchpriority] gets no priority. Images in templates and
    embedded ([data:]) ones are left alone. *)

type t = { lazy_ : int list; high : int option }
(** The images to hint, by their place among the page's images (templates left out), in order. *)

val none : t

val decide : ?held:int list -> Lfm_check.Ctx.t -> t
(** From the page as styled (light, at every screen size), leaving out the images at the places in
    [held], which ship as written. *)

val apply : t -> Lfm_html.Html.node list -> Lfm_html.Html.node list
(** The tree with the hints written; any tree of the same page (lfm's or the browser's), since both
    hold the same images in the same order. *)

val count : t -> int
(** Images hinted. *)
