(** What the rules check: one page, as the browser reads it, with what lfm knows about it. Every
    input a fact or rule reads is a field here, so nothing reaches the checks any other way. *)

type level =
  | Off
  | On of Lfm_base.Severity.t
      (** A rule's level on this page, from config ([rules] in lfm.json): off, or at a severity. *)

val leveled :
  (Lfm_base.Rule_id.t -> level option) -> Lfm_base.Diagnostic.t list -> Lfm_base.Diagnostic.t list
(** Findings at their configured levels: those off dropped, the others at the level set. For
    findings made outside the page's checks (its brief, its deliverables), as the catalogue applies
    levels to the checks' own. *)

val error_page : string -> bool
(** A file a server answers an error with ([404.html], [500/index.html], [error.html]): never
    indexed, so no rule asks it to be. *)

type offer = {
  key : string;  (** Its name under [offers]. *)
  sku : string;
  name : string;
  checkout : string option;  (** The checkout URL. *)
  price : (int * string) option;  (** Amount in minor units, and currency. *)
}
(** An offer the page sells, from [offers] in its config (inherited from the root). *)

type ban = {
  ban : Copy_engine.ban;
  scope : Selector.t option;  (** Only text inside elements it matches. *)
  error : bool;  (** [severity: "error"]; else a warning. *)
  hint : string;
}
(** A [copyBans] entry: wording the project bans. *)

type count = Exactly of int | Range of { min : int; max : int option }

(** Where a requirement counts: in the visible copy (inside elements a selector matches, if it has
    one), or in the page's markup (before [</head>] or [</body>], if it says so). A snippet is
    markup only. *)
type target =
  | Copy of { what : [ `Phrase of string | `Regex of string ]; scope : Selector.t option }
  | Markup of {
      what : [ `Phrase of string | `Snippet of string | `Regex of string ];
      before : [ `Head | `Body ] option;
    }

type require = { target : target; count : count; error : bool; hint : string }
(** A [copyRequires] entry: wording or markup each page must hold, a number of times. *)

type copy = { allow : Copy_engine.allow list; bans : ban list; requires : require list }
(** The page's copy policy from config ([copyAllow], [copyBans], [copyRequires]). *)

val no_copy : copy

type plan = { media : string; moment : string; interaction : string }
(** What a Spine line plans for its section at balanced and immersive ([""] or ["none"]: nothing).
*)

type concept = {
  colors : Lfm_palette.Color.t list;  (** The declared palette. *)
  families : string list;  (** The declared typefaces, each a family or a stack as written. *)
  imagery : int;  (** Planned images, rows waiting on the owner left out. *)
  images : (string * Lfm_base.Image_kind.t) list;
      (** Each planned image: its Imagery row's Image cell and Kind (images.generated). *)
  use : string list;  (** Exact phrases the Copy section requires. *)
  avoid : string list;  (** And forbids. *)
  spine : plan list;  (** Each content section's plan, in order. *)
}
(** The decisions of the page's concept.md the built page is held to (concept.fidelity). *)

type shipped = {
  bytes : int;  (** Its size as it ships. *)
  pixels : (int * int) option;  (** A raster image's width and height. *)
}
(** A file the page loads, as it ships. *)

type paper = {
  label : string;  (** The edition, as findings name it: ["A4 · color"]. *)
  digital : bool;  (** For a tablet, not for paper. *)
  sections : int array;  (** Each printed page's top-level section, by element index. *)
  files : (string * string) list;  (** What the document loads: each URL with its path on disk. *)
  pictures : bool;  (** Its plan calls for pictures. *)
}
(** A printed document: one edition of a printable, its pages fixed-size sections. *)

type answer = {
  status : int;
  headers : (string * string) list;  (** Names lowercased, in order. *)
  cookies : (string * string) list;
      (** Every Set-Cookie line on the way, redirects included, each with the URL that set it. *)
}
(** How a URL answered when lfm fetched it. *)

type fetched = {
  asked : string;  (** The URL lfm check was given. *)
  final : string;  (** Where it answered, after redirects, as fetched (before [--origin]). *)
  answer : answer;
}
(** A page as lfm check fetched it. *)

type t = {
  file : string;
      (** The page's template, or the file [lfm check] reads: where a finding goes when its element
          has no position of its own. *)
  nodes : Lfm_html.Html.node list;  (** The browser's tree of the page. *)
  at : (int -> Lfm_html.Html.at) option;
      (** Where element [i] (pre-order) was written, when the page was built from templates. *)
  bytes : string;  (** The page as it ships, or as it was read. *)
  url : string option;
      (** The page's own URL, as configured: what its canonical must say. [None] for a page lfm did
          not build, whose intended URL only its canonical knows. *)
  served : string option;
      (** Where the page is served, when that is not [url]: a page read from a folder or fetched.
          Its references resolve against it (see {!base}). *)
  fetched : fetched option;
      (** The page as lfm check fetched it. [None]: a file lfm built or read from a folder, which a
          host serves as it is, with 200. *)
  answer : string -> answer option;
      (** How another file lfm check fetched answered, by its absolute URL: what the page loads, its
          origin's robots.txt. [None]: not fetched. *)
  budget : string -> int option;  (** The page's [budgets] from config, by name ([cssKiB]). *)
  offers : offer list;
  asset : string -> string option;
      (** A file the page loads, by its absolute URL: what ships there (a script, a stylesheet). *)
  styles : Lfm_native.Style.doc option;
      (** The page styled by Blitz, when it was: element [i] of the styles is element [i] of the
          page. *)
  level : Lfm_base.Rule_id.t -> level option;
  shipped : string -> shipped option;
      (** A file the page loads, by its absolute URL: its size, and a raster's pixels. *)
  made : string -> Lfm_native.Provenance.t;
      (** Where an image the page shows says it comes from, by its absolute URL or as the [data:]
          URL it is inlined as: its source's metadata, read before encoding drops it. *)
  copy : copy;  (** A rule's configured level; [None]: its default. *)
  concept : concept option;  (** Its concept's decisions, once the page is built from it. *)
  paper : paper option;  (** When it is printed, not shown on screens. *)
  intensity : Lfm_base.Intensity.t option;
      (** Its effective intensity (section 14), for a page lfm builds; [None]: not judged. *)
}

val v :
  ?at:(int -> Lfm_html.Html.at) ->
  ?level:(Lfm_base.Rule_id.t -> level option) ->
  ?url:string ->
  ?served:string ->
  ?fetched:fetched ->
  ?answer:(string -> answer option) ->
  ?budget:(string -> int option) ->
  ?offers:offer list ->
  ?styles:Lfm_native.Style.doc ->
  ?asset:(string -> string option) ->
  ?shipped:(string -> shipped option) ->
  ?made:(string -> Lfm_native.Provenance.t) ->
  ?copy:copy ->
  ?concept:concept ->
  ?paper:paper ->
  ?intensity:Lfm_base.Intensity.t ->
  file:string ->
  bytes:string ->
  Lfm_html.Html.node list ->
  t

val header : t -> string -> string list
(** The values of a header the page was fetched with (its name lowercased); none for a page not
    fetched. *)

val base : t -> string option
(** What the page's references resolve against: where it is served, else its URL. *)
