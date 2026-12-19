open Lfm_base
module V = Lfm_tmpl.Value

type page_in = { page : Discover.page; config : Config.t }

type t = {
  pages : (Discover.page * V.t) list;
  site : V.t;
  findings : Diagnostic.t list;
  settings : Config.t option;
  slash : bool;
  base_url : Url.base option;
}

(* Each offer's price as JSON-LD and text want it: price.decimal ("12.90"), from amountMinor in the
   currency's minor units (5.4: prices are derived from the offer's price). *)
let derive_prices = function
  | V.Map offers ->
      V.Map
        (List.map
           (fun (key, o) ->
             match o with
             | V.Map fields -> (
                 match List.assoc_opt "price" fields with
                 | Some (V.Map p) -> (
                     match (List.assoc_opt "amountMinor" p, List.assoc_opt "currency" p) with
                     | Some (V.Int a), Some (V.Str cur) -> (
                         match Lfm_base.Money.scale cur with
                         | Some scale ->
                             let decimal = Lfm_base.Money.decimal_of_minor a scale in
                             ( key,
                               V.Map
                                 (List.map
                                    (fun (k, v) ->
                                      if k = "price" then
                                        (k, V.Map (p @ [ ("decimal", V.Str decimal) ]))
                                      else (k, v))
                                    fields) )
                         | None -> (key, o))
                     | _ -> (key, o))
                 | _ -> (key, o))
             | _ -> (key, o))
           offers)
  | v -> v

let rec value (c : Config.t) : V.t =
  match c.value with
  | Null -> V.None_
  | Bool b -> V.Bool b
  | Int i -> V.Int i
  | Float f -> V.Float f
  | String s -> V.Str s
  | Array l -> V.List (List.map value l)
  | Object l -> V.Map (List.map (fun (k, (m : Config.member)) -> (k, value m.v)) l)

(* The site's URL style; only the site-wide config sets it, so a page cannot disagree. *)
let slash settings =
  match Option.bind settings (fun c -> Config.get c [ Schema.Key.trailing_slash ]) with
  | Some { value = Bool b; _ } -> b
  | _ -> true

let canonical ~slash p = if p = "/" || not slash then p else p ^ "/"

(* Where a page is served: the base URL's path, then the page's path in the site's URL style. Every
   path a template prints, the link checker reads and the sitemap lists is in this form. *)
let served ~base_url ~slash p = Url.path base_url ^ canonical ~slash p

let output_file ~slash p =
  if p = "/" then "index.html"
  else
    let rel = String.sub p 1 (String.length p - 1) in
    if slash then rel ^ "/index.html" else rel ^ ".html"

let base_url (c : Config.t option) =
  match Option.bind c (fun c -> Config.get c [ Schema.Key.url ]) with
  | Some { value = String u; _ } ->
      (* Every trailing slash: https://x.dev// is https://x.dev. *)
      let rec strip u =
        if String.ends_with ~suffix:"/" u then strip (String.sub u 0 (String.length u - 1)) else u
      in
      Url.base (strip u)
  | _ -> None

let key_finding (m : Config.member) message fix =
  Rule.report Base_rules.config_invalid ~at:(Config.location m.key_origin) message ~fix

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
              (if List.mem k Schema.derived then
                 [
                   key_finding m
                     (Printf.sprintf "%s is derived by lfm; config cannot set it." k)
                     (Printf.sprintf "Rename the key; page.%s comes from the folder structure." k);
                 ]
               else [])
              @
              if in_site && List.mem k Schema.site_wide && m.key_origin.source = Config.Page then
                [
                  key_finding m
                    (Printf.sprintf "%s belongs to the whole site, so only lfm-root.json sets it." k)
                    (Printf.sprintf "Move %s to lfm-root.json." k);
                ]
              else if in_site && List.mem k Schema.page_only && m.key_origin.source = Config.Root
              then
                [
                  key_finding m
                    (Printf.sprintf
                       "%s describes one page, so lfm-root.json would give every page the same one."
                       k)
                    (Printf.sprintf "Move %s to the lfm.json of each page it is true for." k);
                ]
              else []))
          l
    | _ -> []
  in
  Option.fold ~none:[] ~some:check root @ List.concat_map (fun p -> check p.config) pages

(* A page in the URL tree. *)
type node = {
  own : (string * V.t) list;  (** its config fields plus path and url *)
  mutable parent : node option;
  mutable kids : node list;  (** in path order *)
}

let build ?(check = fun _ -> true) ~root pages =
  let pages = List.sort (fun a b -> compare a.page.path b.page.path) pages in
  (* Site-wide settings: lfm-root.json's, or a standalone page's own. *)
  let settings =
    match (root, pages) with Some _, _ -> root | None, p :: _ -> Some p.config | None, [] -> None
  in
  let sl = slash settings and base = base_url settings in
  (* A page's own fields: its config without the base url, plus path and url. *)
  let own (p : page_in) =
    let path = served ~base_url:base ~slash:sl p.page.path in
    let fields =
      match value p.config with
      | V.Map m ->
          List.filter (fun (k, _) -> k <> Schema.Key.url && not (List.mem k Schema.derived)) m
      | _ -> []
    in
    fields @ [ ("path", V.Str path); ("url", V.Str (Url.absolute base path)) ]
    |> List.map (fun (k, v) -> if k = "offers" then (k, derive_prices v) else (k, v))
  in
  let nodes = List.map (fun p -> (p, { own = own p; parent = None; kids = [] })) pages in
  let by_path = Hashtbl.create (List.length pages) in
  List.iter (fun ((p : page_in), n) -> Hashtbl.replace by_path p.page.path n) nodes;
  (* Parent: the nearest page above in the URL tree, found by walking up the path's segments
     (groups without an index page are skipped). O(depth), not O(pages). *)
  let up path =
    match String.rindex_opt path '/' with Some 0 | None -> "/" | Some i -> String.sub path 0 i
  in
  let rec nearest p =
    match Hashtbl.find_opt by_path p with
    | Some n -> Some n
    | None -> if p = "/" then None else nearest (up p)
  in
  (* In reverse path order, so prepending leaves every [kids] in path order. *)
  List.iter
    (fun ((p : page_in), n) ->
      if p.page.path <> "/" then (
        n.parent <- nearest (up p.page.path);
        Option.iter (fun q -> q.kids <- n :: q.kids) n.parent))
    (List.rev nodes);
  let summary n = V.Map n.own in
  let rec ancestors acc n = match n.parent with None -> acc | Some q -> ancestors (q :: acc) q in
  (* Translations: the pages that share a translationKey, in path order, the page itself among
     them; none for a key only one page holds. *)
  let key n =
    match List.assoc_opt Schema.Key.translation_key n.own with
    | Some (V.Str k) -> Some k
    | _ -> None
  in
  let groups = Hashtbl.create 8 in
  List.iter (fun (_, n) -> Option.iter (fun k -> Hashtbl.add groups k n) (key n)) (List.rev nodes);
  let translations n =
    match key n with
    | None -> []
    | Some k -> ( match Hashtbl.find_all groups k with [ _ ] -> [] | l -> List.map summary l)
  in
  let full n =
    V.Map
      (n.own
      @ [
          ("parent", Option.fold ~none:V.None_ ~some:summary n.parent);
          ("children", V.List (List.map summary n.kids));
          ("ancestors", V.List (List.map summary (ancestors [] n)));
          ("translations", V.List (translations n));
        ])
  in
  let values = List.map (fun ((p : page_in), n) -> (p.page, full n)) nodes in
  let site_fields =
    match Option.map value settings with
    | Some (V.Map m) ->
        (* site.url is the base URL as lfm reads it, without a trailing slash, like page.url; a
           page's own address is its url (n.url in site.pages). *)
        List.filter_map
          (fun (k, v) ->
            if k = Schema.Key.pages then None
            else if k = Schema.Key.url && base <> None then
              Some (k, V.Str (Option.fold ~none:"" ~some:Url.to_string base))
            else Some (k, v))
          m
    | _ -> []
  in
  let site = V.Map (site_fields @ [ (Schema.Key.pages, V.List (List.map snd values)) ]) in
  (* site.pages is every page, derived: a pages key in the site-wide config would vanish. *)
  let pages_key =
    match Option.map (fun (c : Config.t) -> c.value) settings with
    | Some (Object l) -> (
        match List.assoc_opt Schema.Key.pages l with
        | Some m ->
            [
              key_finding m "pages is derived by lfm: site.pages lists every page."
                "Rename the key; site.pages comes from the folder structure.";
            ]
        | None -> [])
    | _ -> []
  in
  {
    pages = values;
    site;
    findings =
      pages_key @ key_rules ~in_site:(root <> None) (List.filter (fun p -> check p.page) pages) root;
    settings;
    slash = sl;
    base_url = base;
  }

(* ── Tests ── *)

let%fixture cfg file s = match Config.parse ~file s with Ok c -> c | Error _ -> failwith s
let%fixture pg path dir = { Discover.path; dir; products = [] }
let%fixture field v k = match v with V.Map m -> List.assoc_opt k m | _ -> None
let%fixture str v k = match field v k with Some (V.Str s) -> s | _ -> "?"
let%fixture root () = cfg "lfm-root.json" {|{"url":"https://x.dev/","brand":"X"}|}

let%fixture site_pages () =
  let root = root () in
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

let%fixture m () = build ~root:(Some (root ())) (site_pages ())

let%fixture page path =
  Option.value ~default:V.None_
    (List.find_map
       (fun ((p : Discover.page), v) -> if p.path = path then Some v else None)
       (m ()).pages)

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
  let m = m () in
  str m.site "brand" = "X"
  && match field m.site "pages" with Some (V.List l) -> List.length l = 4 | _ -> false

let%test "a standalone page is a site of one" =
  let p =
    { page = pg "/" "p"; config = cfg "p/lfm.json" {|{"title":"T","url":"https://t.dev/"}|} }
  in
  let m = build ~root:None [ p ] in
  str m.site "title" = "T"
  && match m.pages with [ (_, v) ] -> str v "url" = "https://t.dev/" | _ -> false

let%test "trailingSlash false: paths and files without the slash" =
  let root = cfg "lfm-root.json" {|{"url":"https://x.dev","trailingSlash":false}|} in
  let m =
    build ~root:(Some root)
      [ { page = pg "/a" "s/a"; config = Config.merge ~root ~page:(cfg "s/a/lfm.json" "{}") } ]
  in
  (match m.pages with [ (_, v) ] -> str v "url" = "https://x.dev/a" | _ -> false)
  && (not m.slash)
  && output_file ~slash:false "/a" = "a.html"
  && output_file ~slash:true "/a" = "a/index.html"

let%test "root-only keys and reserved names are errors at their key" =
  let root = root () in
  let bad =
    Config.merge ~root
      ~page:(cfg "s/a/lfm.json" "{\n\"url\": \"https://y.dev/\",\n\"children\": []\n}")
  in
  let m = build ~root:(Some root) [ { page = pg "/a" "s/a"; config = bad } ] in
  List.map
    (fun (d : Diagnostic.t) -> match d.location with Some { at = Some p; _ } -> p.line | _ -> 0)
    m.findings
  = [ 2; 3 ]

let%test "updated dates one page: its own lfm.json sets it, lfm-root.json may not" =
  let root = cfg "lfm-root.json" {|{"url":"https://x.dev","updated":"2026-01-02"}|} in
  let page = cfg "s/a/lfm.json" {|{"updated":"2026-03-04"}|} in
  let m = build ~root:(Some root) [ { page = pg "/a" "s/a"; config = Config.merge ~root ~page } ] in
  List.map (fun (d : Diagnostic.t) -> d.message) m.findings
  = [ "updated describes one page, so lfm-root.json would give every page the same one." ]
  && match m.pages with [ (_, v) ] -> str v "updated" = "2026-03-04" | _ -> false

let%test "page.translations: every page with the translationKey, itself included; none alone" =
  let root = root () in
  let pg' path key =
    {
      page = pg path ("s" ^ path);
      config =
        Config.merge ~root
          ~page:(cfg ("s" ^ path ^ "/lfm.json") (Printf.sprintf {|{"translationKey":"%s"}|} key));
    }
  in
  let m = build ~root:(Some root) [ pg' "/en" "home"; pg' "/de" "home"; pg' "/x" "alone" ] in
  let paths path =
    List.find_map
      (fun ((p : Discover.page), v) ->
        if p.path <> path then None
        else
          match field v "translations" with
          | Some (V.List l) -> Some (List.map (fun t -> str t "path") l)
          | _ -> None)
      m.pages
  in
  paths "/en" = Some [ "/de/"; "/en/" ]
  && paths "/de" = Some [ "/de/"; "/en/" ]
  && paths "/x" = Some []

let%test "a pages key in the site-wide config is an error at the key" =
  let root = cfg "lfm-root.json" {|{"url":"https://x.dev","pages":[1]}|} in
  let m =
    build ~root:(Some root)
      [ { page = pg "/a" "s/a"; config = Config.merge ~root ~page:(cfg "s/a/lfm.json" "{}") } ]
  in
  List.map (fun (d : Diagnostic.t) -> d.message) m.findings
  = [ "pages is derived by lfm: site.pages lists every page." ]

let%test "every trailing slash leaves the base URL" =
  base_url (Some (cfg "lfm-root.json" {|{"url":"https://x.dev//"}|})) = Url.base "https://x.dev"

let%test "under a base path, page.path is where the page is served and page.url is its address" =
  let root = cfg "lfm-root.json" {|{"url":"https://x.dev/docs/"}|} in
  let m =
    build ~root:(Some root)
      [
        { page = pg "/" "s/index"; config = Config.merge ~root ~page:(cfg "s/index/lfm.json" "{}") };
        { page = pg "/a" "s/a"; config = Config.merge ~root ~page:(cfg "s/a/lfm.json" "{}") };
      ]
  in
  let at path =
    List.find_map (fun ((p : Discover.page), v) -> if p.path = path then Some v else None) m.pages
    |> Option.value ~default:V.None_
  in
  str (at "/") "path" = "/docs/"
  && str (at "/a") "path" = "/docs/a/"
  && str (at "/a") "url" = "https://x.dev/docs/a/"
  && served ~base_url:None ~slash:false "/a" = "/a"
  && served ~base_url:(Url.base "https://x.dev/docs") ~slash:false "/" = "/docs/"

let%test "site.url is the base URL without its trailing slash" =
  let root = cfg "lfm-root.json" {|{"url":"https://x.dev/docs/"}|} in
  let m =
    build ~root:(Some root)
      [ { page = pg "/a" "s/a"; config = Config.merge ~root ~page:(cfg "s/a/lfm.json" "{}") } ]
  in
  str m.site "url" = "https://x.dev/docs"
