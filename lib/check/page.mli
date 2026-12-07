(** What the rules check: one page, as the browser reads it, with what lfm knows about it. Every
    input a fact or rule reads is a field here, so nothing reaches the checks any other way. *)

type level =
  | Off
  | On of Lfm_base.Severity.t
      (** A rule's level on this page, from config ([rules] in lfm.json): off, or at a severity. *)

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

type require = {
  what : [ `Phrase of string | `Regex of string | `Snippet of string ];
  html : bool;  (** [scope: "html"]: counted in the page's bytes, not its copy. *)
  before : string option;  (** In the HTML before [</head>] or [</body>] only. *)
  exactly : int option;
  min : int option;
  max : int option;
  in_scope : Selector.t option;
  error : bool;
  hint : string;
}
(** A [copyRequires] entry: wording or markup each page must hold, a number of times. *)

type copy = { allow : Copy_engine.allow list; bans : ban list; requires : require list }
(** The page's copy policy from config ([copyAllow], [copyBans], [copyRequires]). *)

val no_copy : copy

type concept = {
  colors : Color.t list;  (** The declared palette. *)
  families : string list;  (** The declared typefaces, each a family or a stack as written. *)
  imagery : int;  (** Planned images, rows waiting on the owner left out. *)
  use : string list;  (** Exact phrases the Copy section requires. *)
  avoid : string list;  (** And forbids. *)
}
(** The decisions of the page's concept.md the built page is held to (concept.fidelity). *)

type shipped = {
  bytes : int;  (** Its size as it ships. *)
  pixels : (int * int) option;  (** A raster image's width and height. *)
}
(** A file the page loads, as it ships. *)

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
  robots_header : string list;  (** The [X-Robots-Tag] headers it was served with. *)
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
  copy : copy;  (** A rule's configured level; [None]: its default. *)
  concept : concept option;  (** Its concept's decisions, once the page is built from it. *)
}

val v :
  ?at:(int -> Lfm_html.Html.at) ->
  ?level:(Lfm_base.Rule_id.t -> level option) ->
  ?url:string ->
  ?served:string ->
  ?robots_header:string list ->
  ?budget:(string -> int option) ->
  ?offers:offer list ->
  ?styles:Lfm_native.Style.doc ->
  ?asset:(string -> string option) ->
  ?shipped:(string -> shipped option) ->
  ?copy:copy ->
  ?concept:concept ->
  file:string ->
  bytes:string ->
  Lfm_html.Html.node list ->
  t

val base : t -> string option
(** What the page's references resolve against: where it is served, else its URL. *)
