(** Listing images (rewrite/spreadsheet.md 7): 3000 × 2250 JPEGs (1500 × 1125 CSS pixels at twice
    the density) laid out from the real computed cells of the first edition's filled example by
    lfm's own engine, since Etsy wants previews that show the real file. In the order shops show
    them: the strongest view in an app window under the product's name (the thumbnail), every tab
    together, each other tab, and what it works with. Each image is at most 1 MB
    ({!Lfm_deliver.Painted.listing}): its JPEG quality steps down from 90 to fit. Images are kept by
    their content in this process, so an unchanged sheet is never painted twice. *)

type image = Lfm_deliver.Painted.image = { name : string; jpeg : string }

type plan = { file : string; html : string }
(** An image to paint: its file name and its page. *)

val plan :
  ?cover:string ->
  title:string ->
  palette:Xlsx.palette ->
  formulas:int ->
  editions:Workbook.edition list ->
  Fill.t ->
  plan list
(** The images of an edition filled with its example, captions in its language; [formulas] and
    [editions] for the works-with image. The first shows the strongest view: the sheet [cover] names
    (workbook.json's [cover]), else a report with a chart, else the sheet the example fills most,
    under [title] (the edition's product name, {!Start.product}) set large enough to read in a
    shop's thumbnail; the others are captioned with their sheet's name. Each window fills its frame,
    scaled up as well as down, cut to the rows that stay legible in a shop's thumbnail. *)

val paint : plan list -> (image list, string) result
(** Every plan painted, those painted before in this process taken from memory. *)
