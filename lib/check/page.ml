type level = Off | On of Lfm_base.Severity.t

let leveled level =
  List.filter_map (fun (d : Lfm_base.Diagnostic.t) ->
      match level d.rule with
      | Some Off -> None
      | Some (On s) -> Some { d with severity = s }
      | None -> Some d)

(* What a server answers an error with (404.html, 500.html, error/index.html): no search engine
   indexes it, whatever it says. *)
let error_page file =
  let base = Filename.basename file in
  let stem =
    if base = "index.html" || base = "page.html" then Filename.basename (Filename.dirname file)
    else Filename.remove_extension base
  in
  stem = "error" || stem = "404"
  || String.length stem = 3
     && stem.[0] >= '4'
     && stem.[0] <= '5'
     && String.for_all (fun c -> c >= '0' && c <= '9') stem

type offer = {
  key : string;
  sku : string;
  name : string;
  checkout : string option;
  price : (int * string) option;
}

type ban = { ban : Copy_engine.ban; scope : Selector.t option; error : bool; hint : string }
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
type copy = { allow : Copy_engine.allow list; bans : ban list; requires : require list }

let no_copy = { allow = []; bans = []; requires = [] }

type plan = { media : string; moment : string; interaction : string }

type concept = {
  colors : Lfm_palette.Color.t list;  (** The declared palette. *)
  families : string list;  (** The declared typefaces, each a family or a stack as written. *)
  imagery : int;  (** Planned images, rows waiting on the owner left out. *)
  images : (string * Lfm_base.Image_kind.t) list;
      (** Each planned image: its Imagery row's Image cell and Kind (images.generated). *)
  use : string list;  (** Exact phrases the Copy section requires. *)
  avoid : string list;  (** And forbids. *)
  spine : plan list;
}
(** The decisions of the page's concept.md the built page is held to (concept.fidelity). *)

type shipped = { bytes : int; pixels : (int * int) option }

type paper = {
  label : string;
  digital : bool;
  sections : int array;
  files : (string * string) list;
  pictures : bool;
}

type answer = { status : int; headers : (string * string) list; cookies : (string * string) list }
type fetched = { asked : string; final : string; answer : answer }

type t = {
  file : string;
  nodes : Lfm_html.Html.node list;
  at : (int -> Lfm_html.Html.at) option;
  bytes : string;
  url : string option;
  served : string option;
  fetched : fetched option;
  answer : string -> answer option;
  budget : string -> int option;
  offers : offer list;
  asset : string -> string option;
  styles : Lfm_native.Style.doc option;
  level : Lfm_base.Rule_id.t -> level option;
  shipped : string -> shipped option;
  made : string -> Lfm_native.Provenance.t;
  copy : copy;
  concept : concept option;
  paper : paper option;
  intensity : Lfm_base.Intensity.t option;
}

let v ?at ?(level = fun _ -> None) ?url ?served ?fetched ?(answer = fun _ -> None)
    ?(budget = fun _ -> None) ?(offers = []) ?styles ?(asset = fun _ -> None)
    ?(shipped = fun _ -> None) ?(made = fun _ -> Lfm_native.Provenance.Unknown) ?(copy = no_copy)
    ?concept ?paper ?intensity ~file ~bytes nodes =
  {
    file;
    nodes;
    at;
    bytes;
    url;
    served;
    fetched;
    answer;
    budget;
    offers;
    asset;
    styles;
    level;
    shipped;
    made;
    copy;
    concept;
    paper;
    intensity;
  }

let header p k =
  match p.fetched with
  | Some f -> List.filter_map (fun (n, v) -> if n = k then Some v else None) f.answer.headers
  | None -> []

let base p = match p.served with Some s -> Some s | None -> p.url
