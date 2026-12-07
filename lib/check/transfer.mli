(** What a phone downloads for the page (390 by 844 CSS pixels, two device pixels each): for each
    image the srcset candidate the browser picks for its laid-out width ([<picture>] sources with a
    simple width condition included), posters, CSS backgrounds, videos, scripts and stylesheets,
    each file once, with what ships there and whether the first screen needs it. *)

type kind = Css | Js | Image | Video

type item = {
  url : string;  (** Absolute; [""] for inline code. *)
  el : int;  (** The element that loads it. *)
  kind : kind;
  bytes : int option;  (** [None]: not a file lfm ships (another origin). *)
  pixels : (int * int) option;  (** A raster image's size. *)
  first : bool;
      (** On the phone's first screen (above 844 px); a video only with autoplay or preload=auto.
          Without styles, in the first content section. *)
}

type t = {
  items : item list;  (** In document order; each inline [<style>] or [<script>] is one item. *)
  candidates : (int * string list) list;
      (** Each [<img>]'s every candidate, absolute: [src], its srcset and its picture sources. *)
}

val fact : t Ctx.Fact.t

val total : t -> kind -> ?first:bool -> unit -> int
(** Bytes of a kind lfm knows, on the first screen only when [first]. *)

val first_screen : t -> int
(** Bytes of the images and videos the first screen needs. *)
