(** The style model (6.5, section 13): pages styled by Blitz's Stylo cascade and laid out by Taffy,
    at each viewport in light and dark and once with reduced motion requested, read back as every
    element's resolved values (what [getComputedStyle] answers) for the properties asked, and its
    layout box. Fonts are the page's own and one bundled fallback, never the system's, so the answer
    depends only on the project. *)

type file = { url : string; data : string }
(** A file pages load (a stylesheet, a font), by its absolute URL. *)

type input = {
  html : string;  (** The page's bytes, UTF-8. *)
  base : string;  (** Its absolute URL: relative references resolve against it. *)
  sheets : string list;
      (** The stylesheets the page blocks on (absolute URLs among the files), to split for its first
          screen; [[]] for none. *)
}

type doc
(** One page's styles. Elements are in document order, template contents in their place, as in lfm's
    trees. *)

val viewports : (int * int) list
(** Phone, tablet and desktop: 390×844, 768×1024, 1440×900. *)

val relayout : string list
(** What makes the browser lay the page out again on every frame an animation or transition changes
    it: sizes, positions, spacing, border widths and text metrics, shorthands with their longhands.
    In the order a finding names them. *)

val compute :
  ?par:Lfm_par.t ->
  ?files:file list ->
  ?paths:string list ->
  ?sizes:(string * int) list ->
  ?split_any:bool ->
  ?select:string ->
  ?expand:bool ->
  ?print:int * int ->
  ?interact:('k -> bool) ->
  props:string list ->
  ('k * input) list ->
  (('k * (doc, string) Stdlib.result) list, string) Stdlib.result
(** Every page in one call, styled in parallel. [interact] says which pages a script tier gives
    input to, element by element ({!script}'s [responds]): only those judged at balanced or
    immersive need it; all by default. [files] are what the pages load (stylesheets, fonts), sent
    once for all of them. [props] are CSS property names; an unknown one is the outer [Error]. A
    build keeps a page's stylesheets blocking when its first screen needs nearly all of them;
    [split_any] (for [lfm tools critical]) splits them anyway. [select] (for [lfm tools inspect]) is
    a CSS selector each page matches, as browsers match it. A shorthand in [props] is an [Error]
    naming its longhands; with [expand] it stands for them ({!props}). [print] (width, height in CSS
    px): the pages are printed documents, a printable's editions, styled in the print media type at
    that one paper size; every variant a page has reads the paper, so the page checks read a printed
    document as they read a page, and they have no {!metrics}. *)

val longhands : string list -> (string list, string) Stdlib.result
(** The longhands the properties stand for, each shorthand expanded, without styling a page; [Error]
    names a property browsers do not know. *)

val elements : doc -> int

val props : doc -> string array
(** The longhands {!value} reads by index: [props] as asked, each shorthand expanded with [expand].
*)

val name : doc -> int -> string
(** The element's local name: [names] lets a reader check it walks the same tree. *)

val layout : doc -> variant:int -> int
(** Which stored layout the variant is. Two variants of one layout are the same in everything read
    below: dark is light on a page that never names the scheme. *)

val rendered : doc -> variant:int -> int -> bool
(** The element has a box in this variant: not inside [display: none], not template content. *)

val value : doc -> variant:int -> int -> int -> string
(** [value doc ~variant el prop]: the resolved value of the [prop]-th property asked; [""] when the
    element is not rendered. *)

val row : doc -> variant:int -> int -> int
(** Which distinct style the element has in this variant, [-1] when it is not rendered: elements and
    variants with the same row have the same values, so a reader judges each row once. *)

type animation = {
  moves : bool;  (** It changes a position or transform. *)
  starts_hidden : bool;  (** Its first frame has [opacity: 0] or [visibility: hidden]. *)
  relayout : string option;
      (** The first property it changes that lays the page out again on every frame: a size,
          position in the flow, spacing, border width or text metric. *)
}
(** An [@keyframes] animation the page runs. *)

val animation : doc -> string -> animation option
(** An animation by the name [animation-name] gives; [None] when no element runs it or no
    [@keyframes] defines it. *)

type glyph = {
  el : int;
  first : string;
      (** The family the element's [font-family] names first, declared with [@font-face]. *)
  drawn : string;  (** The family that drew the characters instead; [""] for lfm's fallback font. *)
  chars : string;  (** The characters, each once, in order (at most 24). *)
}

val glyphs : doc -> glyph list
(** Characters a first family has no glyph for, so another font draws them, at any width: what a
    browser also draws in another face. *)

val custom : doc -> (string * string) list
(** The custom properties the root and the body hold in any variant, each name and value once, in
    the order first seen: a theme's tokens ([--primary], [210 40% 98%]). *)

type source =
  | Url of { url : string; format : string }  (** Resolved; [format] as written, [""] without. *)
  | Local of string

type face = {
  owner : int;  (** The [<style>] or [<link>] the rule came from, imports included; [-1] if none. *)
  sheet : string;  (** The URL of the stylesheet that holds it: an import, or the page itself. *)
  line : int;  (** In that sheet, from 1. *)
  conditional : bool;  (** Inside [@media], [@supports] or [@container], or a sheet with media. *)
  family : string;  (** As Stylo serialises it; [""] when missing or invalid. *)
  display : string;  (** [""] when missing or invalid. *)
  unicode_range : string;
  sources : source list;  (** Valid sources in order; invalid ones dropped, as browsers do. *)
}
(** An [@font-face] rule of the page's author stylesheets, as the browser parsed it. *)

val faces : doc -> face list

type critical =
  | Split of string
      (** The rules the first screens need, of every blocking stylesheet in order: laid out with
          them alone, every element a first screen shows keeps its box and paints the same. *)
  | Kept of string  (** Why the stylesheets keep blocking. *)
  | Failed of string  (** A stylesheet the split could not read. *)

val critical : doc -> critical option
(** Critical CSS (6.5, tier 2), derived from the layout this model is made of: [None] when the input
    named no [sheets]. *)

(** {2 Scripts (6.5, tier 3)}

    A page with scripts is loaded once more with them run (QuickJS against a DOM bound to Blitz, on
    a virtual clock), at the phone in light, through [DOMContentLoaded], [load] and two seconds of
    virtual time. Scripts of other sites are not run; a local file a script asks for is served from
    [files], and [paths] (every URL the site serves) tells which others exist. *)

type problem_kind =
  | Uncaught  (** An uncaught exception or promise rejection. *)
  | Console  (** [console.error]. *)
  | Not_found  (** A local file that is not there (HTTP 404). *)
  | Unverified  (** An API the checks' engine does not implement; what it does is not checked. *)
  | Deprecated
      (** A deprecated API Chrome reports in its Issues panel: the message is Chrome's issue type
          ([PrefixedRequestAnimationFrame]), the element the script that used it. *)
  | Cookie_written
      (** What a script wrote to [document.cookie], as written; the element is the script. *)
  | Blocking_listener
      (** A touch or wheel listener scrolling waits for that never calls [preventDefault]: the
          message is the event type, the element the listener's target (or its script). *)
  | Scroll_layout  (** A scroll listener that forced a layout: the element is its script. *)
  | Frame_loop
      (** Animation frames still requested at the end of the run: the message is the frames' script
          work in milliseconds on a phone, the element the script. *)
  | Fast_timer
      (** A timer repeating more often than every 100 ms at the end of the run: the message is its
          interval in milliseconds, the element the script. *)
  | Offscreen_video  (** A video a script plays while it is off the screen. *)

type problem = {
  kind : problem_kind;
  message : string;  (** Chrome's wording, with the script's path, line and column first. *)
  el : int;  (** The script's element (or the element whose file failed), [-1] for none. *)
  count : int;  (** How often it happened. *)
}

type moving = {
  el : int;  (** [-1] for an element a script made, or the page itself. *)
  label : string;
  how : string;
}

type moved = {
  el : int;
  by : [ `Scroll | `Script ];
      (** Its opacity or transform changed as the page scrolled with the scripts responding, or a
          script animated it ([element.animate]) with motion. *)
}

type response = {
  el : int;  (** An element given a visitor's input. *)
  event : string;  (** [click], [input], [keydown], [pointermove], [toggle], …. *)
  changed : int;
      (** How many other elements it changed: their text, value, box, transform, opacity or whether
          they render; not their colours, and not what changes by itself in the time. *)
}

type stretch = {
  width : int;  (** The screen size: width and height. *)
  height : int;
  from : float;  (** From this offset down the page to [upto], in CSS px. *)
  upto : float;
  faint : bool;  (** Only faded content shows there (from 15 % opacity), rather than nothing. *)
}

type script = {
  problems : problem list;
  off : int * bool;
      (** Without scripts: the words that render (as [innerText] counts them) and whether a legible
          main heading shows on the phone's first screen, finite animations ended. *)
  on : int * bool;  (** The same once the scripts ran. *)
  reduced : moving list option;
      (** What still moves with reduced motion requested, judged on the page as its scripts left it
          (a second load with the preference set): what scripts animate or scroll smoothly, and
          every element's CSS motion. [None] when the scripts neither moved anything nor asked for
          the preference: the page as served is the judge. *)
  empty : stretch list option;
      (** Where nothing legible shows as a visitor scrolls half a screen at a time with the scripts
          responding (a second at each position), at each screen size, judged as [layout.empty]
          judges frames. [None] when the scripts neither change the page nor respond to scrolling:
          the page as served is the judge. *)
  layouts : int;  (** Layouts the scripts forced by reading geometry after a change. *)
  reads : string list;
      (** Every local URL the scripts read or asked for, found or not, without query or fragment (a
          folder's URL with its [index.html] too): what the result depends on besides the page and
          its stylesheets. *)
  moved : moved list;
      (** What moves on its own at the phone or the desktop, in element order: section 14. *)
  responds : response list;
      (** Each element that listens for input (or, for listeners on the document, each control a
          handler could serve), given one input on a document of its own, at most 24. *)
}

val script : doc -> script option
(** [None] for a page without a script a browser would run. *)

val painted : doc -> (int * int * string) option
(** The page at the desktop in light, painted whole down to 12,000 CSS px at a quarter of its CSS
    pixels: width, height and RGB rows, three bytes a pixel. [None] for a printed document. *)

val selected : doc -> (int list, string) result option
(** The elements [select] matched, in document order; [Error] when browsers would not read it as a
    selector; [None] when none was asked. *)

(** {2 Lighthouse's metrics (6.5, tier 3)}

    Lantern, Lighthouse's load simulator, on the load lfm knows: every request the page as served
    makes at the phone (its real size, text gzipped as hosts serve it, priority, what finds it), the
    main thread's work (parsing, styling and layout by the page's size, scripts by their measured
    work in the engine), with Lighthouse's mobile settings (slow 4G, a 4x slower CPU) and a static
    host that answers at once. [sizes] are the served files' sizes. *)

type metrics = {
  fcp : float;  (** First Contentful Paint, ms. *)
  lcp : float;  (** Largest Contentful Paint, ms. *)
  si : float;  (** Speed Index, ms. *)
  tbt : float;  (** Total Blocking Time, ms. *)
  tti : float;  (** Time to Interactive, ms. *)
  cls : float;  (** Cumulative Layout Shift: unsized images, and what scripts moved on load. *)
}

val metrics : doc -> (metrics, string) result
(** Or why Lantern could not simulate the load. *)

val realign : doc -> from:int array -> names:string array -> doc
(** The model of a tree that an edit only inserted unrendered elements into, as if computed from it:
    [from.(j)] is the new tree's element [j] in the old one, or [-1] for an inserted element, named
    [names.(j)], which has no box in any variant. *)

val base : doc -> string
(** The URL the page was styled at: what its references resolve against. *)

val box : doc -> variant:int -> int -> float * float * float * float
(** The border box where it shows, as [getBoundingClientRect] answers on the unscrolled page: x, y
    from the page's top left, width, height, in CSS pixels, after every 2D transform; for an inline
    element without a box of its own (a link in a paragraph), the union of its line fragments;
    inside an inline SVG, the bounds usvg paints (none for what is never painted, such as [defs] or
    [title]). *)

val box_at : doc -> variant:int -> int -> int -> float
(** One number of {!box}: 0 x, 1 y, 2 width, 3 height; nothing allocated where it is inlined. *)

val covers : doc -> variant:int -> int -> float -> float -> bool
(** The point lies in the element's {!box} (its edges included); nothing allocated. *)

val paint : doc -> variant:int -> int -> int
(** Where the element comes in the order Blitz paints (stacking contexts, z-index, tree order): of
    two elements where neither holds the other, the higher paints on top. [-1] when not painted. *)

type run = {
  start : int;  (** Byte range in the text. *)
  stop : int;
  owner : int;  (** The element whose text it is; [-1] for none. *)
  line : int;  (** Index into [lines]. *)
  x : float;  (** Where it shows on the page, as {!box}: x, y, width, height. *)
  y : float;
  w : float;
  h : float;
  ground : (float * float * float) option;
      (** Where the run stands on more than flat colours (an image, a gradient, media, a filter or a
          blend mode around or under it): the relative luminance of the painted ground under it,
          text left out, at its 10th, 50th and 90th percentile. [None] on flat colours, which the
          styles answer exactly. *)
}
(** A run of glyphs on one line, all of one element. *)

type text = {
  root : int;  (** The element holding the lines: a block with inline content. *)
  text : string;  (** What it reads, white space collapsed; an inline box is U+FFFC. *)
  lines : (int * int) array;  (** Each line's byte range in [text], top to bottom. *)
  runs : run array;
  inks : (int * (float * float * float * float)) array;
      (** The elements owning runs here whose filters (their own and the boxes' around them) show
          their ink in another colour than their [color]: that colour, straight sRGB RGBA from 0 to
          1. *)
}
(** An inline root's text as laid out: where its lines break and where each piece shows. *)

val texts : doc -> variant:int -> text array
(** Every inline root of the page in this variant, in document order. *)

val scale : doc -> variant:int -> int -> float
(** How much the element's own units are scaled on the page: 1 without transforms, the root svg's
    viewBox fit times every transform inside an SVG. A font size times it is the size text renders
    at; 0 when the element is not rendered. *)

val hover_lifted : doc -> int * int option
(** How many elements a [:hover] rule moves up (a [transform] or [translate] that lifts it), and the
    first of them: each element once, whichever rules lift it. *)

type pseudo = Before | After

val pseudo_row : doc -> variant:int -> int -> pseudo -> int
(** The element's [::before] or [::after] style row in this variant; [-1] when it has none, or no
    box. *)

val pseudo_value : doc -> variant:int -> int -> pseudo -> int -> string
(** A property of the element's pseudo-element; [""] when it has none in this variant. *)

val pseudo_box : doc -> variant:int -> int -> pseudo -> float * float * float * float
(** The pseudo-element's border box from the page's top left, as {!box}. *)
