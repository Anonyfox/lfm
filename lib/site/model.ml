open Lfm_base
module V = Lfm_tmpl.Value

type page_in = { page : Discover.page; config : Config.t }
type t = { pages : (Discover.page * V.t) list; site : V.t; findings : Diagnostic.t list }

let rec value (c : Config.t) : V.t =
  match c.value with
  | Null -> V.None_
  | Bool b -> V.Bool b
  | Int i -> V.Int i
  | Float f -> V.Float f
  | String s -> V.Str s
  | Array l -> V.List (List.map value l)
  | Object l -> V.Map (List.map (fun (k, (m : Config.member)) -> (k, value m.v)) l)

let slash root page =
  let from c =
    match Config.get c [ "trailingSlash" ] with Some { value = Bool b; _ } -> Some b | _ -> None
  in
  match Option.bind root from with Some b -> b | None -> Option.value ~default:true (from page)

let canonical ~slash p = if p = "/" || not slash then p else p ^ "/"

let output_file ~slash p =
  if p = "/" then "index.html"
  else
    let rel = String.sub p 1 (String.length p - 1) in
    if slash then rel ^ "/index.html" else rel ^ ".html"

let base_url (c : Config.t option) =
  match Option.bind c (fun c -> Config.get c [ "url" ]) with
  | Some { value = String u; _ } ->
      if String.length u > 0 && u.[String.length u - 1] = '/' then
        String.sub u 0 (String.length u - 1)
      else u
  | _ -> ""

let reserved = [ "path"; "parent"; "children"; "ancestors" ]
let root_only = [ "url"; "trailingSlash"; "assets" ]

let key_finding (m : Config.member) message fix : Diagnostic.t =
  {
    rule = Rule_id.v "config.invalid";
    severity = Severity.Error;
    location =
      Some
        {
          file = m.key_origin.file;
          line = m.key_origin.span.start.line;
          column = m.key_origin.span.start.column;
        };
    message;
    fix;
  }

let key_rules ~in_site (pages : page_in list) (root : Config.t option) =
  let seen = Hashtbl.create 16 in
  let check (c : Config.t) =
    match c.value with
    | Object l ->
        List.concat_map
          (fun (k, (m : Config.member)) ->
            let at = (m.key_origin.file, m.key_origin.span.start.offset) in
            if Hashtbl.mem seen at then []
            else (
              Hashtbl.add seen at ();
              (if List.mem k reserved then
                 [
                   key_finding m
                     (Printf.sprintf "%s is derived by lfm; config cannot set it." k)
                     (Printf.sprintf "Rename the key; page.%s comes from the folder structure." k);
                 ]
               else [])
              @
              if in_site && List.mem k root_only && Filename.basename m.key_origin.file = "lfm.json"
              then
                [
                  key_finding m
                    (Printf.sprintf "%s belongs to the whole site, so only lfm-root.json sets it." k)
                    (Printf.sprintf "Move %s to lfm-root.json." k);
                ]
              else []))
          l
    | _ -> []
  in
  Option.fold ~none:[] ~some:check root @ List.concat_map (fun p -> check p.config) pages

let build ~root pages =
  let pages = List.sort (fun a b -> compare a.page.path b.page.path) pages in
  let site_cfg =
    match (root, pages) with Some r, _ -> Some r | None, [ p ] -> Some p.config | None, _ -> None
  in
  let sl = match pages with p :: _ -> slash root p.config | [] -> true in
  let base = base_url site_cfg in
  (* A page's own fields: its config without the base url, plus path and url. *)
  let own (p : page_in) =
    let path = canonical ~slash:sl p.page.path in
    let fields =
      match value p.config with
      | V.Map m -> List.filter (fun (k, _) -> k <> "url" && not (List.mem k reserved)) m
      | _ -> []
    in
    fields @ [ ("path", V.Str path); ("url", V.Str (base ^ path)) ]
  in
  let owns = Hashtbl.create (List.length pages) in
  List.iter (fun p -> Hashtbl.replace owns p.page.path (own p)) pages;
  let summary path = V.Map (Hashtbl.find owns path) in
  (* Parent: the nearest page above in the URL tree, found by walking up the path's segments
     (groups without an index page are skipped). O(depth), not O(pages). *)
  let up path =
    match String.rindex_opt path '/' with Some 0 | None -> "/" | Some i -> String.sub path 0 i
  in
  let parent_of path =
    if path = "/" then None
    else
      let rec go p = if Hashtbl.mem owns p then Some p else if p = "/" then None else go (up p) in
      go (up path)
  in
  let parents = Hashtbl.create (List.length pages) in
  List.iter (fun p -> Hashtbl.replace parents p.page.path (parent_of p.page.path)) pages;
  let children = Hashtbl.create 16 in
  List.iter
    (fun p ->
      match Hashtbl.find parents p.page.path with
      | Some q ->
          Hashtbl.replace children q
            (p.page.path :: (try Hashtbl.find children q with Not_found -> []))
      | None -> ())
    (List.rev pages);
  let rec ancestors path =
    match Hashtbl.find parents path with None -> [] | Some p -> ancestors p @ [ p ]
  in
  let full (p : page_in) =
    let path = p.page.path in
    V.Map
      (Hashtbl.find owns path
      @ [
          ("parent", match Hashtbl.find parents path with Some q -> summary q | None -> V.None_);
          ( "children",
            V.List (List.map summary (try Hashtbl.find children path with Not_found -> [])) );
          ("ancestors", V.List (List.map summary (ancestors path)));
        ])
  in
  let values = List.map (fun p -> (p.page, full p)) pages in
  let site_fields =
    match Option.map value site_cfg with
    | Some (V.Map m) -> List.filter (fun (k, _) -> k <> "pages") m
    | _ -> []
  in
  let site = V.Map (site_fields @ [ ("pages", V.List (List.map snd values)) ]) in
  { pages = values; site; findings = key_rules ~in_site:(root <> None) pages root }

(* ── Tests ── *)

let cfg file s =
  match Json_src.parse ~file s with Ok v -> Config.of_source ~file v | Error _ -> failwith s

let pg path dir = { Discover.path; dir }
let field v k = match v with V.Map m -> List.assoc_opt k m | _ -> None
let str v k = match field v k with Some (V.Str s) -> s | _ -> "?"
let root = cfg "lfm-root.json" {|{"url":"https://x.dev/","brand":"X"}|}

let site_pages =
  [
    {
      page = pg "/" "s/index";
      config = Config.merge ~root ~page:(cfg "s/index/lfm.json" {|{"title":"Home"}|});
    };
    {
      page = pg "/blog" "s/blog/index";
      config = Config.merge ~root ~page:(cfg "s/blog/index/lfm.json" {|{"title":"Blog"}|});
    };
    {
      page = pg "/blog/a" "s/blog/a";
      config = Config.merge ~root ~page:(cfg "s/blog/a/lfm.json" {|{"title":"A"}|});
    };
    {
      page = pg "/docs/x" "s/docs/x";
      config = Config.merge ~root ~page:(cfg "s/docs/x/lfm.json" {|{"title":"X"}|});
    };
  ]

let m = build ~root:(Some root) site_pages
let page path = List.assoc path (List.map (fun ((p : Discover.page), v) -> (p.path, v)) m.pages)

let%test "paths in the slash form, urls from the base" =
  str (page "/blog/a") "path" = "/blog/a/"
  && str (page "/blog/a") "url" = "https://x.dev/blog/a/"
  && str (page "/") "path" = "/"

let%test "parent, children and ancestors follow the URL tree; groups without index are skipped" =
  (match field (page "/blog/a") "parent" with Some p -> str p "title" = "Blog" | None -> false)
  && (match field (page "/docs/x") "parent" with Some p -> str p "title" = "Home" | None -> false)
  && (match field (page "/") "children" with
    | Some (V.List l) -> List.map (fun v -> str v "title") l = [ "Blog"; "X" ]
    | _ -> false)
  && (match field (page "/blog/a") "ancestors" with
    | Some (V.List l) -> List.map (fun v -> str v "title") l = [ "Home"; "Blog" ]
    | _ -> false)
  && field (page "/") "parent" = Some V.None_

let%test "site is the root's config plus every page" =
  str m.site "brand" = "X"
  && match field m.site "pages" with Some (V.List l) -> List.length l = 4 | _ -> false

let%test "a standalone page is a site of one" =
  let p =
    { page = pg "/" "p"; config = cfg "p/lfm.json" {|{"title":"T","url":"https://t.dev/"}|} }
  in
  let m = build ~root:None [ p ] in
  str m.site "title" = "T" && str (snd (List.hd m.pages)) "url" = "https://t.dev/"

let%test "trailingSlash false: paths and files without the slash" =
  let root = cfg "lfm-root.json" {|{"url":"https://x.dev","trailingSlash":false}|} in
  let m =
    build ~root:(Some root)
      [ { page = pg "/a" "s/a"; config = Config.merge ~root ~page:(cfg "s/a/lfm.json" "{}") } ]
  in
  str (snd (List.hd m.pages)) "url" = "https://x.dev/a"
  && output_file ~slash:false "/a" = "a.html"
  && output_file ~slash:true "/a" = "a/index.html"

let%test "root-only keys and reserved names are errors at their key" =
  let bad =
    Config.merge ~root
      ~page:(cfg "s/a/lfm.json" "{\n\"url\": \"https://y.dev/\",\n\"children\": []\n}")
  in
  let m = build ~root:(Some root) [ { page = pg "/a" "s/a"; config = bad } ] in
  List.map (fun (d : Diagnostic.t) -> (Option.get d.location).line) m.findings = [ 2; 3 ]
