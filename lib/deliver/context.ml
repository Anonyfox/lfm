module Config = Lfm_site.Config

type t = {
  dir : string;
  path : string;
  config : Config.t option;
  config_file : string;
  taken : string -> bool;
  copy : Lfm_check.Page.copy option;
  today : Lfm_research.Day.t;
  base : Lfm_site.Url.base option;
  served : string;
}

let get (c : t) keys = Option.bind c.config (fun cfg -> Config.get cfg keys)

let string c keys =
  match get c keys with Some { Config.value = String s; _ } -> Some s | _ -> None

let lang c = Option.value ~default:"en" (string c [ "language" ])
let seller c = string c [ "seller"; "name" ]

let offers c =
  match get c [ "offers" ] with Some { Config.value = Object m; _ } -> List.map fst m | _ -> []

let levels c = Lfm_check.Catalogue.levels (Option.map Config.to_json (get c [ "rules" ]))
let settings c kind = get c [ "deliverables"; kind ]

let offer c kind =
  match string c [ "deliverables"; kind; "offer" ] with
  | None -> None
  | Some name -> (
      match
        ( get c [ "offers"; name; "price"; "amountMinor" ],
          string c [ "offers"; name; "price"; "currency" ] )
      with
      | Some { Config.value = Int m; _ }, Some cur -> Some (m, cur)
      | _ -> None)

let kinds = [ "book"; "paper"; "printable"; "spreadsheet"; "document"; "deck"; "bundle" ]

let kind_of id =
  List.find_opt
    (fun k ->
      id = k
      ||
      let p = k ^ "-" in
      String.starts_with ~prefix:p id
      && Path.readable (String.sub id (String.length p) (String.length id - String.length p)))
    kinds

let ids (c : t) =
  let dir = Filename.concat c.dir "deliverables" in
  let folders =
    if Sys.file_exists dir && Sys.is_directory dir then
      List.filter (fun n -> Sys.is_directory (Filename.concat dir n)) (Lfm_base.Fs.entries dir)
    else []
  in
  let keys =
    match get c [ "deliverables" ] with
    | Some { Config.value = Object m; _ } -> List.map fst m
    | _ -> []
  in
  (* A product by its folder; a bundle, which needs none, by its key as well. *)
  let named =
    folders @ List.filter (fun k -> kind_of k = Some "bundle" && not (List.mem k folders)) keys
  in
  let found = List.filter_map (fun id -> Option.map (fun k -> (id, k)) (kind_of id)) named in
  List.concat_map (fun k -> List.sort compare (List.filter (fun (_, k') -> k' = k) found)) kinds

let in_shops c kind = string c [ "deliverables"; kind; "sell" ] = Some "shops"

let pictured c id =
  in_shops c id
  ||
  match get c [ "deliverables" ] with
  | Some { Config.value = Object m; _ } ->
      List.exists
        (fun (key, (mem : Config.member)) ->
          kind_of key = Some "bundle"
          && Config.get mem.v [ "sell" ]
             |> Option.map (fun (v : Config.t) -> v.value)
             = Some (String "shops")
          &&
          match Config.get mem.v [ "units" ] with
          | Some { Config.value = Array vs; _ } ->
              List.exists (fun (v : Config.t) -> v.value = String id) vs
          | _ -> true)
        m
  | _ -> false

let folder (c : t) kind = Filename.concat c.dir (Filename.concat "deliverables" kind)

let exists c kind =
  let d = folder c kind in
  Sys.file_exists d && Sys.is_directory d

let distribution (c : t) kind =
  match String.split_on_char '/' c.path |> List.filter (( <> ) "") with
  | [] -> kind
  | segs -> String.concat "/" segs ^ "/" ^ kind

type input = {
  id : string;
  dir : string;
  page : string;
  config : Config.t option;
  config_file : string;
  offers : string list;
  offer : (int * string) option;
  taken : string -> bool;
  lang : string;
  seller : string option;
  copy : Lfm_check.Page.copy option;
  today : Lfm_research.Day.t;
  pictured : bool;
}

let input (c : t) kind =
  {
    id = kind;
    dir = folder c kind;
    page = c.path;
    config = settings c kind;
    config_file = c.config_file;
    offers = offers c;
    offer = offer c kind;
    taken = c.taken;
    lang = lang c;
    seller = seller c;
    copy = c.copy;
    today = c.today;
    pictured = pictured c kind;
  }

let v ?config ?copy ?(taken = fun _ -> false) ?(today = Lfm_research.Day.today ()) ?base
    ?(path = "/") dir =
  {
    dir;
    path;
    config;
    config_file = Filename.concat dir "lfm.json";
    taken;
    copy;
    today;
    base;
    served = Lfm_site.Url.path base ^ path;
  }

let title c = string c [ "title" ]

let public_url (c : t) path =
  Option.map
    (fun _ -> Lfm_site.Url.absolute c.base (Lfm_site.Url.path c.base ^ "/" ^ path ^ "/"))
    c.base

let public_path (c : t) path = Lfm_site.Url.path c.base ^ "/" ^ path ^ "/"

let%test "a page's settings for one kind, read once for every kind alike" =
  let cfg =
    match
      Config.parse ~file:"lfm.json"
        {|{"language":"de","seller":{"name":"Acme GmbH"},"offers":{"main":{"price":{"amountMinor":1900,"currency":"EUR"}}},"deliverables":{"deck":{"offer":"main","sell":"shops"}}}|}
    with
    | Ok c -> c
    | Error _ -> failwith "parse"
  in
  let c = v ~config:cfg ~path:"/talks/briefing" "site/talks/briefing" in
  let i = input c "deck" in
  i.lang = "de" && i.seller = Some "Acme GmbH" && i.offers = [ "main" ]
  && i.offer = Some (1900, "EUR")
  && in_shops c "deck"
  && (not (in_shops c "paper"))
  && i.dir = "site/talks/briefing/deliverables/deck"
  && distribution c "deck" = "talks/briefing/deck"
  && distribution (v "x") "deck" = "deck"
  && offer c "paper" = None
