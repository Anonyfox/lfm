(** A printable's editions, rendered and numbered in memory (rewrite/printable.md 5, steps 1–2): the
    template checked once, rendered for every edition in parallel, its top-level sections the pages,
    page numbers, counts and references filled in, each edition wrapped in its document. *)

type art =
  | Drawn
  | Owner
  | Licensed
  | Generated
  | No_art
      (** Where the plan's pictures come from ([Art:] in its Deliverables block): drawn by the
          agent, the owner's, licensed, generated with an image model, or none. *)

type look = { families : string list; colors : Lfm_palette.Color.t list; art : art option }
(** The page concept's Type (as written: a family or a stack) and Palette: what the printable is set
    in. *)

type input = {
  dir : string;  (** The printable's folder: [<page>/deliverables/printable]. *)
  config : Lfm_site.Config.t option;  (** [deliverables.printable]. *)
  page : Lfm_tmpl.Value.t;  (** The page's value: [page] in the template. *)
  site : Lfm_tmpl.Value.t;
  site_shape : Lfm_tmpl.Check.shape;
  components : Lfm_tmpl.Component.t list;  (** The site's, from [_shared/]. *)
  lang : string;  (** The page's language. *)
  title : string;  (** The page's title: the name unless [name] is set. *)
  seller : string option;  (** [seller.name]. *)
  rules : Lfm_base.Json.t option;
      (** The page's [rules]: its levels apply to the printable's findings as to the page's. *)
  look : look option;
      (** The page concept's look, once the page has a concept: the printable holds to it. *)
  copy : Lfm_check.Page.copy;
      (** The page's copy policy ([copyAllow], [copyBans]): the copy rules hold the printable's
          prose to it as they hold the page's. *)
}

type page = {
  number : int;
  part : string option;  (** The part this page starts ([data-part]). *)
  cut : bool;  (** A page to cut out ([data-cut]). *)
  at : Html.at;  (** Where its section was written. *)
}

type edition = {
  edition : Edition.t;
  document : Html.node list;  (** The whole HTML document: base CSS, printable.css, the pages. *)
  pages : page list;
}

type t = {
  name : string;
  version : string option;
  editions : edition list;  (** Empty when any finding is an error. *)
  calls : string list option;
      (** The components the template calls, in any branch; [None] when it does not parse. *)
  findings : Lfm_base.Diagnostic.t list;
}

val file : string
(** [printable.html], the file whose presence makes a printable. *)

val folder : string -> string
(** A page folder's printable folder. *)

val build : ?par:Lfm_par.t -> ?max_bytes:int -> input -> t
(** [max_bytes]: what one edition may render before it is stopped (default 64 MiB). *)

val base_css : Edition.t -> string
(** What every edition's document starts with: each top-level section exactly one page of the paper,
    the 6.35 mm safe inset as its padding ([--safe]). *)

val safe_mm : float

val resolve_components : Html.node list -> Html.node list
(** A component's relative [src] and [href], resolved to its folder under [/_shared/<name>/], where
    the layout serves its files: as a page's are. *)

val merge : Edition.t list -> Lfm_base.Diagnostic.t list list -> Lfm_base.Diagnostic.t list
(** Each edition's findings as one list: a finding of every edition once, one of some editions
    naming them. *)
