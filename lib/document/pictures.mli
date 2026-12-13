(** Listing images (rewrite/document.md 8): 3000 × 2250 JPEGs (1500 × 1125 CSS pixels at twice the
    density) painted by lfm's own engine around the real first pages of the showcase edition's
    documents, since Etsy wants previews that show the real item. In the order shops show them: the
    first document under the product's name (the thumbnail), every document together, each further
    document, and what the set works with. Captions in the listing's language, set in the Look's
    heading face on its accent's tint. Each image is at most {!max_bytes}. Images are kept by their
    content ({!Lfm_deliver.Painted}), in memory and in the project's [.lfm/listing], so an unchanged
    page is never painted twice. *)

type image = { name : string; jpeg : string }

type shot = {
  title : string;  (** The document's title. *)
  jpeg : string;  (** Its first page as the print shows it. *)
  ratio : float;  (** Its paper's height over its width. *)
}

type plan = { file : string; html : string; files : Lfm_native.Style.file list }
(** An image to paint: its file name, its page and what the page loads (the shots, the faces). *)

val width : int
val height : int

val max_images : int
(** Etsy's 20, the most a shop shows. *)

val max_bytes : int
(** 1 MiB: what shops take without shrinking. *)

val plan :
  lang:string ->
  name:string ->
  theme:Lfm_office.Theme.t ->
  fonts:Lfm_office.Fonts.t ->
  editions:Edition.t list ->
  shot list ->
  plan list
(** [01-<title>.jpg] the first document alone under [name], [02-documents.jpg] up to five side by
    side under ["{} documents"], [03-…] each further document under its title, and
    [NN-works-with.jpg] (Word, Google Docs, Pages, LibreOffice; every edition; fonts included);
    twenty at most. No shots, no images. *)

val paint : plan list -> (image list, string) result
(** Every plan painted, those painted before taken as they are. *)

val painted : unit -> int
(** Images painted (not taken from a store) by this process so far: for tests and measurement. *)
