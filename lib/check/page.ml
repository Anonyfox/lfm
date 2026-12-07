type level = Off | On of Lfm_base.Severity.t

type offer = {
  key : string;
  sku : string;
  name : string;
  checkout : string option;
  price : (int * string) option;
}

type ban = { ban : Copy_engine.ban; scope : Selector.t option; error : bool; hint : string }

type require = {
  what : [ `Phrase of string | `Regex of string | `Snippet of string ];
  html : bool;
  before : string option;
  exactly : int option;
  min : int option;
  max : int option;
  in_scope : Selector.t option;
  error : bool;
  hint : string;
}

type copy = { allow : Copy_engine.allow list; bans : ban list; requires : require list }

let no_copy = { allow = []; bans = []; requires = [] }

type shipped = { bytes : int; pixels : (int * int) option }

type t = {
  file : string;
  nodes : Lfm_html.Html.node list;
  at : (int -> Lfm_html.Html.at) option;
  bytes : string;
  url : string option;
  served : string option;
  robots_header : string list;
  budget : string -> int option;
  offers : offer list;
  asset : string -> string option;
  styles : Lfm_native.Style.doc option;
  level : Lfm_base.Rule_id.t -> level option;
  shipped : string -> shipped option;
  copy : copy;
}

let v ?at ?(level = fun _ -> None) ?url ?served ?(robots_header = []) ?(budget = fun _ -> None)
    ?(offers = []) ?styles ?(asset = fun _ -> None) ?(shipped = fun _ -> None) ?(copy = no_copy)
    ~file ~bytes nodes =
  {
    file;
    nodes;
    at;
    bytes;
    url;
    served;
    robots_header;
    budget;
    offers;
    asset;
    styles;
    level;
    shipped;
    copy;
  }

let base p = match p.served with Some s -> Some s | None -> p.url
