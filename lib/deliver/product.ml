open Lfm_base

type public = { address : string; html : Html.node list }

type t = {
  id : string;
  kind : Kind.t;
  name : string;
  page : string;
  path : string option;
  public : public option;
  output : (string * string) list;
  package : string;
  distribution : (string * string) list;
  previews : (string * string) list;
  findings : Diagnostic.t list;
  editions : (string * int) list;
  stores : bool;
  owner : string list;
  step : string option;
  calls : string list option;
  sell : Settings.sell option;
  goods : Goods.t option;
  lang : string;
  folder_at : Diagnostic.location;
}

(* A page's title without the seller it ends with ("Kit | Harbour Safety"), which the link back
   already names. *)
let page_name ~seller title =
  let seps = [ " | "; " - "; " \xe2\x80\x93 "; " \xe2\x80\x94 "; " \xc2\xb7 " ] in
  match
    List.find_map
      (fun sep ->
        let tail = sep ^ seller in
        if
          seller <> ""
          && String.ends_with ~suffix:tail title
          && String.length title > String.length tail
        then Some (String.sub title 0 (String.length title - String.length tail))
        else None)
      seps
  with
  | Some t -> t
  | None -> title

let v (c : Context.t) ?id ~kind ~name ?settings ?goods ?(output = []) ?(distribution = [])
    ?(previews = []) ?(editions = []) ?stores ?(owner = []) ?step ?(calls = Some []) findings =
  let id = Option.value id ~default:(Kind.name kind) in
  let inside = Context.distribution c id in
  let under = List.map (fun (p, b) -> (inside ^ "/" ^ p, b)) in
  let lang = match settings with Some (s : Settings.t) -> s.lang | None -> Context.lang c in
  (* Where the goods go: an unlisted page behind the checkout, or a public one for a freebie. *)
  let path, public, placed =
    match (settings, goods) with
    | Some { Settings.sell = Page; path = Some p; _ }, Some g ->
        (Some p, None, Goods.sold ~lang ~path:p g)
    | Some { Settings.sell = Free; path = Some p; _ }, Some g ->
        (* Its own description for search and shares, when it has one. *)
        let g =
          match Context.string c [ "deliverables"; id; "description" ] with
          | Some d when String.trim d <> "" -> { g with summary = String.trim d }
          | _ -> g
        in
        let back =
          Option.map
            (fun t -> { Goods.label = page_name ~seller:g.byline t; href = c.served })
            (Context.title c)
        in
        let files, html = Goods.free ~lang ~path:p ~url:(Context.public_url c p) ~back g in
        (None, Some { address = Context.public_path c p; html }, files)
    | Some { Settings.sell = Page; path = Some p; _ }, None -> (Some p, None, [])
    | _ -> (None, None, [])
  in
  (* What the author wrote that buyers read beside the files: its name and a freebie's description
     as config sets them, and what the kind hands over (a guide sheet's lines). The copy rules read
     it here, once, for every kind. *)
  let written =
    match goods with
    | None -> []
    | Some g ->
        let key k =
          match Context.string c [ "deliverables"; id; k ] with
          | Some v when String.trim v <> "" ->
              [ Prose.v ~lang ~at:(Settings.at (Context.input c id) k) (String.trim v) ]
          | _ -> []
        in
        key "name"
        @ (match settings with Some { Settings.sell = Free; _ } -> key "description" | _ -> [])
        @ g.prose
  in
  {
    id;
    kind;
    name;
    page = c.path;
    path;
    output = placed @ output;
    package = inside;
    distribution = under distribution;
    previews = under previews;
    findings =
      Lfm_check.Page.leveled (Context.levels c) (findings @ Prose.check ?copy:c.copy written);
    editions;
    stores = Option.value ~default:(Context.in_shops c id) stores;
    owner;
    step;
    calls;
    sell = Option.map (fun (s : Settings.t) -> s.sell) settings;
    goods;
    public;
    lang;
    folder_at = Settings.at (Context.input c id) "path";
  }

(* The folder a product's page and files are served from, by the output's first file. *)
let served_folder t =
  match (t.path, t.public, t.output) with
  | Some p, _, _ -> Some p
  | None, Some _, (index, _) :: _ -> Some (Filename.dirname index)
  | _ -> None

let folder ~output ~distribution t =
  match (served_folder t, t.output, t.distribution) with
  | Some f, _ :: _, _ -> Some (Filename.concat output f)
  | _, _, _ :: _ -> Some (Filename.concat distribution t.package)
  | _ -> None

let collisions ?(reserved = []) products =
  let seen = Hashtbl.create 16 in
  List.iter (fun (folder, kind, page) -> Hashtbl.replace seen folder (kind, page)) reserved;
  List.filter_map
    (fun t ->
      match served_folder t with
      | None -> None
      | Some f -> (
          match Hashtbl.find_opt seen f with
          | Some (kind, page) ->
              Some
                (Rule.report Deliver_rules.path ~at:t.folder_at
                   (Printf.sprintf "The %s on %s takes the folder %s, which the %s on %s has."
                      (Kind.name t.kind) t.page (Text.quote f) (Kind.name kind) page)
                   ~fix:"Give each product its own path.")
          | None ->
              Hashtbl.replace seen f (t.kind, t.page);
              None))
    products

let leaks products pages =
  List.concat_map
    (fun t ->
      match t.path with
      | None -> []
      | Some path ->
          List.filter_map
            (fun (template, bytes) ->
              if Text.contains bytes path then
                Some
                  (Rule.at Deliver_rules.leak template
                     (Printf.sprintf
                        "The page names the download folder %s: anyone could take the files \
                         without paying."
                        (Text.quote path))
                     ~fix:
                       "Remove the link or text; buyers reach the download page from the \
                        checkout's success URL only.")
              else None)
            pages)
    products

let%test "a page that names a download folder leaks it; one that does not, does not" =
  let c = Context.v "p" in
  let sold =
    v c ~kind:Deck ~name:"Briefing"
      ~settings:{ lang = "en"; sell = Page; path = Some "q7m2xk9vbp4tw8rn" }
      ~output:[ ("q7m2xk9vbp4tw8rn/index.html", "") ]
      []
  in
  let quiet = v c ~kind:Paper ~name:"Paper" [] in
  match
    leaks [ sold; quiet ]
      [ ("a.html", {|<a href="/q7m2xk9vbp4tw8rn/">get</a>|}); ("b.html", "<p>Buy</p>") ]
  with
  | [ d ] -> (
      d.rule = Rule.id Deliver_rules.leak
      && match d.location with Some l -> l.file = "a.html" | None -> false)
  | _ -> false

let%test "files go inside the kind's folder; the folder is the download folder, else the package's"
    =
  let c = Context.v ~path:"/talks" "site/talks" in
  let t = v c ~kind:Deck ~name:"x" ~distribution:[ ("en/deck.zip", "z") ] [] in
  t.distribution = [ ("talks/deck/en/deck.zip", "z") ]
  && folder ~output:"out" ~distribution:"dist" t = Some "dist/talks/deck"
  && folder ~output:"out" ~distribution:"dist"
       (v c ~kind:Deck ~name:"x"
          ~settings:{ lang = "en"; sell = Page; path = Some "q7m2xk9vbp4tw8rn" }
          ~output:[ ("q7m2xk9vbp4tw8rn/a", "") ]
          [])
     = Some "out/q7m2xk9vbp4tw8rn"

let%test "goods sold on the page go to an unlisted folder; a freebie's to a public one, linked back"
    =
  let c =
    Context.v
      ~base:(Option.get (Lfm_site.Url.base "https://x.dev/docs"))
      ~path:"/talks"
      ~config:
        (Result.get_ok (Lfm_site.Config.parse ~file:"lfm.json" {|{"title":"Talks that land"}|}))
      "site/talks"
  in
  let g =
    Goods.v ~name:"Handout" [ { name = "handout.pdf"; bytes = "%PDF"; label = "PDF"; note = "" } ]
  in
  let sold =
    v c ~kind:Document ~name:"Handout"
      ~settings:{ lang = "en"; sell = Page; path = Some "q7m2xk9vbp4tw8rn" }
      ~goods:g []
  in
  let free =
    v c ~kind:Document ~name:"Handout"
      ~settings:{ lang = "en"; sell = Free; path = Some "talk-handout" }
      ~goods:g []
  in
  let bundled =
    v c ~kind:Document ~name:"Handout"
      ~settings:{ lang = "en"; sell = Bundle; path = None }
      ~goods:g []
  in
  List.map fst sold.output = [ "q7m2xk9vbp4tw8rn/index.html"; "q7m2xk9vbp4tw8rn/handout.pdf" ]
  && sold.public = None && free.path = None
  && Option.map (fun p -> p.address) free.public = Some "/docs/talk-handout/"
  && Text.contains
       (List.assoc "talk-handout/index.html" free.output)
       {|<a href="/docs/talks">Talks that land</a>|}
  && Text.contains
       (List.assoc "talk-handout/index.html" free.output)
       "https://x.dev/docs/talk-handout/"
  && folder ~output:"out" ~distribution:"dist" free = Some "out/talk-handout"
  && bundled.output = [] && bundled.goods <> None

let%test "two products in one folder: the second is told, at its path" =
  let c = Context.v ~path:"/a" "a" and c' = Context.v ~path:"/b" "b" in
  let g = Goods.v ~name:"x" [] in
  let free c =
    v c ~kind:Paper ~name:"x"
      ~settings:{ lang = "en"; sell = Free; path = Some "free-paper" }
      ~goods:g []
  in
  match collisions [ free c; free c' ] with
  | [ d ] -> Text.contains d.message "/b takes the folder \"free-paper\", which the paper on /a has"
  | _ -> false

let%test "a page's title loses the seller it ends with; any other title stays" =
  page_name ~seller:"Harbour Safety" "Fire Kit | Harbour Safety" = "Fire Kit"
  && page_name ~seller:"Harbour Safety" "Fire Kit \xe2\x80\x94 Harbour Safety" = "Fire Kit"
  && page_name ~seller:"Harbour Safety" "Harbour Safety" = "Harbour Safety"
  && page_name ~seller:"" "Fire Kit | X" = "Fire Kit | X"

let%test
    "the author's words on a download page go through the copy rules, at where they were written" =
  let ctx description =
    Context.v ~path:"/talks"
      ~config:
        (Result.get_ok
           (Lfm_site.Config.parse ~file:"lfm.json"
              (Printf.sprintf
                 {|{"title":"Talks","deliverables":{"document":{"sell":"free","path":"talk-handout","description":%S}}}|}
                 description)))
      "site/talks"
  in
  let found ?(prose = []) description =
    (v (ctx description) ~kind:Document ~name:"Handout"
       ~settings:{ lang = "en"; sell = Free; path = Some "talk-handout" }
       ~goods:(Goods.v ~prose ~name:"Handout" [])
       [])
      .findings
  in
  let copy (d : Diagnostic.t) = String.starts_with ~prefix:"copy." (Rule_id.to_string d.rule) in
  let hype = "Unlock the power of every talk with this game-changing, revolutionary handout." in
  List.exists copy (found hype)
  && List.for_all
       (fun (d : Diagnostic.t) ->
         (not (copy d))
         ||
         match d.location with
         | Some l -> String.ends_with ~suffix:"lfm.json" l.file
         | None -> false)
       (found hype)
  && (not (List.exists copy (found "The slides of the talk as a two-page handout, A4 and Letter.")))
  && List.exists copy
       (found
          ~prose:[ Prose.v ~lang:"en" ~at:(Diagnostic.file ~line:4 "workbook.json") hype ]
          "The slides of the talk as a two-page handout.")
