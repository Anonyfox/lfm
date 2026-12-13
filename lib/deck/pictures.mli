(** Listing images (rewrite/deck.md 8, survey 7.7): 3000 × 2250 JPEGs (1500 × 1125 CSS pixels at
    twice the density) painted by lfm's own engine around the real slides of the showcase language,
    since shops want previews that show the real item. In the order shops show them: the first
    deck's cover under the product's name (the thumbnail), every deck's cover together, each further
    deck's cover, a notes page beside the quiz sheet's first page, and what the decks work with.
    Captions in the listing's language, set in the Look's heading face on its accent's tint. Each
    image is at most {!max_bytes}. Images are kept by their content ({!Lfm_deliver.Painted}), in
    memory and in the project's [.lfm/listing], so an unchanged image is never painted twice. *)

type image = { name : string; jpeg : string }

type shot = {
  title : string;  (** The deck's title. *)
  facts : string;  (** Its facts in the listing's language ({!Wording.facts}). *)
  cover : string;  (** Its first slide as the print shows it, JPEG, 16:9. *)
}

type page = { jpeg : string; ratio : float  (** Its paper's height over its width. *) }
(** A printed page: a notes page or the quiz sheet's first. *)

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
  langs:string list ->
  notes:page option ->
  quiz:page option ->
  shot list ->
  plan list
(** [01-<title>.jpg] the first cover under [name]; with more than one deck [02-decks.jpg] up to four
    covers side by side under ["{} decks"]; each further deck's cover under its title and facts;
    [NN-<title>-notes.jpg] the notes page beside the quiz sheet's first page when there are any; and
    [NN-works-with.jpg] (PowerPoint, Google Slides, Keynote, LibreOffice; [langs]; fonts included);
    twenty at most. No shots, no images. *)

val paint : plan list -> (image list, string) result
(** Every plan painted, those painted before taken as they are. *)

val painted : unit -> int
(** Images painted (not taken from a store) by this process so far: for tests and measurement. *)
