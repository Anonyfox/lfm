(* Go lfm's config to the new lfm.json (rewrite/migrate.md 4.2), and several pages' configs to a
   site's root and remainders (4.1). *)
open Lfm_base
module J = Json_src
module Schema = Lfm_site.Schema

type page = {
  config : Json.t;
  urls : (string * string) list;
  browser_data : string list;
  footer : Json.t option;
  findings : Diagnostic.t list;
}

let rec plain (s : J.t) : Json.t =
  match s.value with
  | J.Null -> `Null
  | J.Bool b -> `Bool b
  | J.Int i -> `Int i
  | J.Float f -> `Float f
  | J.String x -> `String x
  | J.Array l -> `List (List.map plain l)
  | J.Object l -> `Assoc (List.map (fun ((k : J.key), v) -> (k.name, plain v)) l)

let own_keys = List.map (fun (k : Schema.key) -> k.name) Schema.keys

(* What a data key may not become at the top level, and why. *)
let reserved k =
  if List.mem k own_keys then Some "one of lfm's own keys"
  else if List.mem k Schema.derived then Some "a field lfm derives for every page"
  else if List.mem k Schema.retired_keys then Some "a Go lfm key lfm refuses"
  else None

(* The validation settings that are top-level keys now. *)
let validation_keys = [ "rules"; "budgets"; "copyBans"; "copyRequires"; "copyAllow" ]

(* The fields of a schema object, in the schema's order: an offer's, a deliverable kind's. *)
let fields path =
  match Schema.describe path with
  | Some (_, fs) -> Some (List.filter_map (fun (f, _) -> if f = "" then None else Some f) fs)
  | None -> None

(* Rule levels: a renamed rule under its new ID; a fixed rule's level dropped, since lfm refuses one
   (Schema: research and concept rules hold every page). The first level for an ID wins. *)
let levels (v : J.t) : Json.t =
  match v.value with
  | J.Object l ->
      let seen = Hashtbl.create 64 in
      `Assoc
        (List.filter_map
           (fun ((k : J.key), x) ->
             let id =
               match Rule_id.of_string k.name with
               | Ok id -> (
                   match Rule.find id with
                   | Some r when Rule.fixed r -> None
                   | Some _ -> Some k.name
                   | None -> (
                       match Rule.renamed k.name with
                       | Some r -> Some (Rule_id.to_string (Rule.id r))
                       | None -> Some k.name))
               | Error _ -> Some k.name
             in
             match id with
             | Some id when not (Hashtbl.mem seen id) ->
                 Hashtbl.replace seen id ();
                 Some (id, plain x)
             | _ -> None)
           l)
  | _ -> plain v

let page ~file (src : J.t) ~data =
  let findings = ref [] in
  let report ?(file = file) (span : J.span) message fix =
    findings :=
      Rule.report Migrate_rules.config ~at:(J.location ~file span) message ~fix :: !findings
  in
  let own = Hashtbl.create 16 in
  let set k v = Hashtbl.replace own k v in
  (* The author's keys in order, each with where it was written: (name, value, file, span, Go
     path). *)
  let author = ref [] in
  let urls = ref [] and browser = ref [] and footer = ref (Some (`Assoc [])) in
  let top =
    match src.value with
    | J.Object l -> l
    | _ ->
        report src.span "lfm.json holds no JSON object, so it is no Go lfm config."
          "Make it the Go project's config object, then migrate.";
        []
  in
  let find k = List.find_map (fun ((key : J.key), v) -> if key.name = k then Some v else None) in
  let language =
    match find "language" top with Some { value = J.String s; _ } -> Some s | _ -> None
  in
  (* urls first: offers name theirs. *)
  (match List.find_opt (fun ((k : J.key), _) -> k.name = "urls") top with
  | Some (_, { value = J.Object l; _ }) ->
      List.iter
        (fun ((k : J.key), (v : J.t)) ->
          match v.value with
          | J.String u -> urls := (k.name, u) :: !urls
          | _ ->
              report k.key_span
                (Printf.sprintf "urls.%s is not a URL string, so no template can link it." k.name)
                "Write the URL as a string, then migrate.")
        l
  | Some ((k : J.key), _) ->
      report k.key_span "urls is not an object of named URLs."
        "Write it as {\"name\": \"https://…\"}, then migrate."
  | None -> ());
  let urls = List.rev !urls in
  let offers (k : J.key) (v : J.t) =
    let order = Option.value ~default:[] (fields "offers.x") in
    match v.value with
    | J.Object l ->
        set "offers"
          (`Assoc
             (List.filter_map
                (fun ((name : J.key), (o : J.t)) ->
                  let path = "data.commerce.offers." ^ name.name in
                  match o.value with
                  | J.Object fs ->
                      let kept =
                        List.filter_map
                          (fun ((f : J.key), (x : J.t)) ->
                            match f.name with
                            | "checkoutUrlKey" -> (
                                match x.value with
                                | J.String u -> (
                                    match List.assoc_opt u urls with
                                    | Some url -> Some ("checkout", `String url)
                                    | None ->
                                        report x.span
                                          (Printf.sprintf
                                             "%s.checkoutUrlKey is %s, which names no URL in urls."
                                             path (Text.quote u))
                                          (Printf.sprintf
                                             "Add urls.%s with the checkout URL, or name a key \
                                              urls has, then migrate."
                                             u);
                                        None)
                                | _ ->
                                    report x.span
                                      (path ^ ".checkoutUrlKey is not the name of a URL in urls.")
                                      "Write the key of its checkout URL in urls as a string, then \
                                       migrate.";
                                    None)
                            | n when List.mem n order && n <> "checkout" -> Some (n, plain x)
                            | n ->
                                report f.key_span
                                  (Printf.sprintf "%s.%s has no place in an offer, which holds %s."
                                     path n (Text.list_and order))
                                  "Remove it from the offer, or move it into data, then migrate.";
                                None)
                          fs
                      in
                      let field n = Option.map (fun v -> (n, v)) (List.assoc_opt n kept) in
                      Some (name.name, `Assoc (List.filter_map field order))
                  | _ ->
                      report o.span
                        (path ^ " is not an offer object.")
                        "Write it as {\"sku\": …, \"name\": …, \"checkoutUrlKey\": …, \"price\": \
                         …}, then migrate.";
                      None)
                l))
    | _ ->
        report k.key_span "data.commerce.offers is not an object of named offers."
          "Write it as {\"name\": { … }}, then migrate."
  in
  let data_key (k : J.key) (v : J.t) =
    match v.value with
    | J.Object l ->
        List.iter
          (fun ((dk : J.key), (dv : J.t)) ->
            match (dk.name, dv.value) with
            | "commerce", J.Object cs ->
                let rest =
                  List.filter
                    (fun ((ck : J.key), cv) ->
                      if ck.name = "offers" then (
                        offers ck cv;
                        false)
                      else true)
                    cs
                in
                if rest <> [] then
                  author :=
                    ( "commerce",
                      plain { dv with value = J.Object rest },
                      file,
                      dk.key_span,
                      "data.commerce" )
                    :: !author
            | name, _ -> author := (name, plain dv, file, dk.key_span, "data." ^ name) :: !author)
          l
    | _ ->
        report k.key_span "data is not an object of named values."
          "Write it as {\"name\": value}, then migrate."
  in
  let build (k : J.key) (v : J.t) =
    let none (k : J.key) path =
      report k.key_span
        (Printf.sprintf "%s is not a Go lfm build setting, and lfm has no place for it." path)
        "Remove it, then migrate."
    in
    match v.value with
    | J.Object l ->
        List.iter
          (fun ((bk : J.key), (bv : J.t)) ->
            match (bk.name, bv.value) with
            | "assets", _ -> ()
            | "browserData", J.Array paths ->
                List.iter
                  (fun (p : J.t) ->
                    match p.value with
                    | J.String s -> browser := s :: !browser
                    | _ ->
                        report p.span "build.browserData holds a value that is no config path."
                          "Write each entry as a dotted path such as \"data.prices\", then migrate.")
                  paths
            | "browserData", _ ->
                report bk.key_span "build.browserData is not a list of config paths."
                  "Write it as [\"data.prices\", …], then migrate."
            | "validation", J.Object vs ->
                List.iter
                  (fun ((vk : J.key), vv) ->
                    if vk.name = "rules" then set "rules" (levels vv)
                    else if List.mem vk.name validation_keys then set vk.name (plain vv)
                    else none vk ("build.validation." ^ vk.name))
                  vs
            | _ -> none bk ("build." ^ bk.name))
          l
    | _ -> none k "build"
  in
  let deliverables (v : J.t) =
    match v.value with
    | J.Object kinds ->
        `Assoc
          (List.filter_map
             (fun ((kind : J.key), (d : J.t)) ->
               let path = "deliverables." ^ kind.name in
               match (fields path, d.value) with
               | None, _ ->
                   report kind.key_span
                     (Printf.sprintf "%s is no kind of deliverable lfm makes." path)
                     "Remove it, or name a kind lfm makes (lfm config explains deliverables), then \
                      migrate.";
                   None
               | Some _, (J.Null | J.Bool _ | J.Int _ | J.Float _ | J.String _ | J.Array _) ->
                   Some (kind.name, plain d)
               | Some known, J.Object fs ->
                   let lang =
                     match find "language" fs with
                     | Some { value = J.String s; _ } -> Some s
                     | _ -> language
                   in
                   Some
                     ( kind.name,
                       `Assoc
                         (List.filter_map
                            (fun ((f : J.key), (x : J.t)) ->
                              match (kind.name, f.name, x.value, lang) with
                              (* One list for every language became a list per language
                                 (rewrite/document.md 3): the deliverable's. *)
                              | ("document" | "deck"), "papers", J.Array _, Some l ->
                                  Some ("papers", `Assoc [ (l, plain x) ])
                              | "book", "kind", _, _ ->
                                  report f.key_span
                                    "deliverables.book.kind moved to the Kind line of \
                                     deliverables/book/concept.md."
                                    "Write the kind in the concept's Kind line (lfm skills book \
                                     shows the format), remove the key, then migrate.";
                                  None
                              | _, n, _, _ when List.mem n known -> Some (n, plain x)
                              | _, n, _, _ ->
                                  report f.key_span
                                    (Printf.sprintf "%s.%s has no place in lfm, whose %s takes %s."
                                       path n kind.name (Text.list_and known))
                                    "Remove it from the Go config (or move what it says where the \
                                     message names), then migrate.";
                                  None)
                            fs) ))
             kinds)
    | _ -> plain v
  in
  List.iter
    (fun ((k : J.key), (v : J.t)) ->
      match k.name with
      | "schemaVersion" | "links" | "urls" -> ()
      | "url" | "language" | "title" | "description" | "socialImage" | "social" | "seller"
      | "jsonld" ->
          set k.name (plain v)
      | "footer" -> (
          match v.value with
          | J.Bool false -> footer := None
          | J.Object _ -> footer := Some (plain v)
          | _ ->
              report v.span "footer is neither false nor an object, as Go lfm took it."
                "Write false, or the footer's settings as an object, then migrate.")
      | "build" -> build k v
      | "data" -> data_key k v
      | "deliverables" -> set "deliverables" (deliverables v)
      | n ->
          report k.key_span
            (Printf.sprintf "%s is not a Go lfm key, so the new config has no place for it." n)
            "Move it into data (the page's own values), or remove it, then migrate.")
    top;
  (* data/<k>.json after the inline data, by name, as Go read them. *)
  let inline = List.map (fun (n, _, _, _, _) -> n) !author in
  List.iter
    (fun (f, (j : J.t)) ->
      let k = Filename.remove_extension (Filename.basename f) in
      if List.mem k inline then
        report ~file:f j.span
          (Printf.sprintf "%s and data.%s in lfm.json both set %s." f k k)
          "Keep one of them, then migrate."
      else author := (k, plain j, f, j.span, "data/" ^ k ^ ".json") :: !author)
    (List.sort (fun (a, _) (b, _) -> compare (Filename.basename a) (Filename.basename b)) data);
  let author = List.rev !author in
  let names = List.map (fun (n, _, _, _, _) -> n) author in
  let author =
    List.filter
      (fun (name, _, f, span, from) ->
        match reserved name with
        | None -> true
        | Some why ->
            let rec free i =
              let c = name ^ "Data" ^ if i = 1 then "" else string_of_int i in
              if List.mem c names || reserved c <> None then free (i + 1) else c
            in
            let rename = free 1 in
            report ~file:f span
              (Printf.sprintf "%s would become the top-level key %s, which is %s." from name why)
              (if String.ends_with ~suffix:".json" from then
                 Printf.sprintf
                   "Rename it to data/%s.json, and .data.%s to .data.%s in the templates, then \
                    migrate."
                   rename name rename
               else
                 Printf.sprintf
                   "Rename it to data.%s, and .data.%s to .data.%s in the templates, then migrate."
                   rename name rename);
            false)
      author
  in
  {
    config =
      `Assoc
        (List.filter_map (fun k -> Option.map (fun v -> (k, v)) (Hashtbl.find_opt own k)) own_keys
        @ List.map (fun (n, v, _, _, _) -> (n, v)) author);
    urls;
    browser_data = List.rev !browser;
    footer = !footer;
    findings = List.rev !findings;
  }

let new_path = function
  | "data" :: "commerce" :: "offers" :: _ :: "checkoutUrlKey" :: _ -> None
  | "data" :: "commerce" :: "offers" :: rest -> Some ("offers" :: rest)
  | [ "data"; "commerce" ] -> None
  | "data" :: k :: rest -> if reserved k = None then Some (k :: rest) else None
  | "build" :: "validation" :: k :: rest when List.mem k validation_keys -> Some (k :: rest)
  | "deliverables" :: ("document" | "deck") :: "papers" :: _ -> None
  | "deliverables" :: "book" :: "kind" :: _ -> None
  | k :: _ when List.mem k Schema.retired_keys -> None
  | p -> Some p

(* ── A site's root and each page's own ── *)

type site = { root : Json.t; pages : Json.t list }

(* JSON values compare whatever order their keys were written in. *)
let rec canonical : Json.t -> Json.t = function
  | `Assoc l -> `Assoc (List.sort compare (List.map (fun (k, v) -> (k, canonical v)) l))
  | `List l -> `List (List.map canonical l)
  | v -> v

let same a b = canonical a = canonical b

(* What every value shares: all of it when all are equal; for objects, the keys all have, each
   shared in turn. An offer is one compact value (design section 2): shared only whole. *)
let rec common path = function
  | [] -> None
  | v :: rest
    when let cv = canonical v in
         List.for_all (fun r -> canonical r = cv) rest ->
      Some v
  | `Assoc fields :: rest when match path with [ "offers"; _ ] -> false | _ -> true ->
      let objs = List.filter_map (function `Assoc l -> Some l | _ -> None) rest in
      if List.length objs <> List.length rest then None
      else
        let shared =
          List.filter_map
            (fun (k, x) ->
              let others = List.filter_map (List.assoc_opt k) objs in
              if List.length others <> List.length objs then None
              else Option.map (fun c -> (k, c)) (common (path @ [ k ]) (x :: others)))
            fields
        in
        if shared = [] then None else Some (`Assoc shared)
  | _ -> None

(* A value without what the root holds of it; [None] when nothing is left. *)
let rec minus v s =
  if same v s then None
  else
    match (v, s) with
    | `Assoc l, `Assoc sl -> (
        match
          List.filter_map
            (fun (k, x) ->
              match List.assoc_opt k sl with
              | None -> Some (k, x)
              | Some sx -> Option.map (fun r -> (k, r)) (minus x sx))
            l
        with
        | [] -> None
        | rest -> Some (`Assoc rest))
    | _ -> Some v

let site ~base_url configs =
  let url = Schema.Key.url in
  let fields = function `Assoc l -> l | _ -> [] in
  let without_url c = `Assoc (List.filter (fun (k, _) -> k <> url) (fields c)) in
  let rest = List.map without_url configs in
  let shared = match common [] rest with Some (`Assoc l) -> l | _ -> [] in
  let first = match configs with c :: _ -> fields c | [] -> [] in
  let root =
    List.filter_map
      (fun (k, _) ->
        if k = url then Some (k, `String base_url)
        else Option.map (fun v -> (k, v)) (List.assoc_opt k shared))
      first
  in
  let root = if List.mem_assoc url root then root else (url, `String base_url) :: root in
  {
    root = `Assoc root;
    pages = List.map (fun c -> Option.value ~default:(`Assoc []) (minus c (`Assoc shared))) rest;
  }

(* ── Tests ── *)

let%fixture src file text =
  match J.parse ~file text with Ok j -> j | Error _ -> failwith ("not JSON: " ^ text)

let%fixture go ?(data = []) text =
  page ~file:"shop/bar/lfm.json" (src "shop/bar/lfm.json" text)
    ~data:(List.map (fun (f, t) -> (f, src f t)) data)

let%fixture show j = Json.to_string j
let%fixture said (p : page) = List.map (fun (d : Diagnostic.t) -> d.message) p.findings

(* A shop page as Go lfm wrote it, cut down. *)
let%fixture shop =
  {|{
  "schemaVersion": 1,
  "url": "https://shop.example.de/betreiben/barkarte/",
  "language": "de",
  "title": "Barkarte kalkulieren",
  "description": "Getränkekalkulation für deine Bar.",
  "socialImage": {"src": "assets/images/share.jpg", "alt": "Barkarte"},
  "seller": {"name": "GastroRocket GmbH", "imprint": "Hamburg"},
  "urls": {"impressum": "https://example.de/impressum", "checkout": "https://buy.stripe.com/8x2"},
  "links": {"legal": "impressum"},
  "build": {
    "validation": {
      "rules": {"spreadsheet.sheets": "off", "design.mono": "error"},
      "budgets": {"cssKiB": 38, "imageKiB": 3500},
      "copyBans": [{"phrase": "hidden gem", "severity": "error"}]
    },
    "assets": {"overrides": {"assets/styles/main.css": "inline"}},
    "browserData": ["data.drinks", "urls.checkout"]
  },
  "deliverables": {
    "document": {"sell": "bundle", "version": "2026.1", "papers": ["a4"]},
    "bundle": {"name": "Mappe", "units": ["document"], "sell": "page", "path": "qj02xd6ablcrs60z1aqtda", "offer": "mappe"}
  },
  "jsonld": {"@type": "Product", "name": "{{.data.commerce.offers.mappe.name}}"},
  "data": {
    "commerce": {"offers": {"mappe": {"sku": "mappe-bar", "name": "Mappe", "checkoutUrlKey": "checkout", "price": {"amountMinor": 3900, "currency": "EUR"}, "stripe": {"priceId": "price_1"}}}},
    "price": "39 €",
    "drinks": [{"name": "Gin Tonic"}]
  },
  "footer": false
}|}

let%test
    "a Go shop page: lfm's keys in schema order, then the author's; urls, browserData and footer \
     handed on" =
  let p = go ~data:[ ("shop/bar/data/site.json", {|{"name": "Bar"}|}) ] shop in
  p.findings = []
  && show p.config
     = {|{"title":"Barkarte kalkulieren","description":"Getränkekalkulation für deine Bar.","url":"https://shop.example.de/betreiben/barkarte/","language":"de","offers":{"mappe":{"sku":"mappe-bar","name":"Mappe","checkout":"https://buy.stripe.com/8x2","price":{"amountMinor":3900,"currency":"EUR"},"stripe":{"priceId":"price_1"}}},"socialImage":{"src":"assets/images/share.jpg","alt":"Barkarte"},"seller":{"name":"GastroRocket GmbH","imprint":"Hamburg"},"jsonld":{"@type":"Product","name":"{{.data.commerce.offers.mappe.name}}"},"budgets":{"cssKiB":38,"imageKiB":3500},"rules":{"spreadsheet.sheets":"off","design.mono":"error"},"copyBans":[{"phrase":"hidden gem","severity":"error"}],"deliverables":{"document":{"sell":"bundle","version":"2026.1","papers":{"de":["a4"]}},"bundle":{"name":"Mappe","units":["document"],"sell":"page","path":"qj02xd6ablcrs60z1aqtda","offer":"mappe"}},"price":"39 €","drinks":[{"name":"Gin Tonic"}],"site":{"name":"Bar"}}|}
  && p.urls
     = [ ("impressum", "https://example.de/impressum"); ("checkout", "https://buy.stripe.com/8x2") ]
  && p.browser_data = [ "data.drinks"; "urls.checkout" ]
  && p.footer = None

let%test "the built-in footer: {} when Go showed it by default, its settings when given" =
  let base = {|{"title": "T"|} in
  (go (base ^ "}")).footer = Some (`Assoc [])
  && (go (base ^ {|, "footer": {"wordmark": "x.de"}}|})).footer
     = Some (`Assoc [ ("wordmark", `String "x.de") ])
  && said (go (base ^ {|, "footer": true}|}))
     = [ "footer is neither false nor an object, as Go lfm took it." ]

let%test "an offer whose checkoutUrlKey names no URL is migrate.config at the key's value" =
  let p =
    go
      {|{"urls": {"checkout": "https://buy.stripe.com/1"},
"data": {"commerce": {"offers": {"a": {"sku": "a", "checkoutUrlKey": "checkout"},
  "b": {"sku": "b", "checkoutUrlKey": "chekout"}}}}}|}
  in
  (match p.findings with
    | [ d ] ->
        Rule_id.to_string d.rule = "migrate.config"
        && d.message
           = "data.commerce.offers.b.checkoutUrlKey is \"chekout\", which names no URL in urls."
        && d.location = Some (Diagnostic.file ~line:3 ~column:39 "shop/bar/lfm.json")
    | _ -> false)
  && show p.config
     = {|{"offers":{"a":{"sku":"a","checkout":"https://buy.stripe.com/1"},"b":{"sku":"b"}}}|}

let%test
    "a data key or data file named like an lfm key is migrate.config with a rename; a near name is \
     the author's" =
  let p =
    go
      ~data:[ ("shop/bar/data/title.json", {|"x"|}); ("shop/bar/data/titles.json", "[]") ]
      "{\"data\": {\n\"offers\": [], \"offer\": 1, \"path\": \"/x\", \"offersData\": 2}}"
  in
  List.map (fun (d : Diagnostic.t) -> (d.message, d.fix, d.location)) p.findings
  = [
      ( "data.offers would become the top-level key offers, which is one of lfm's own keys.",
        "Rename it to data.offersData2, and .data.offers to .data.offersData2 in the templates, \
         then migrate.",
        Some (Diagnostic.file ~line:2 ~column:1 "shop/bar/lfm.json") );
      ( "data.path would become the top-level key path, which is a field lfm derives for every page.",
        "Rename it to data.pathData, and .data.path to .data.pathData in the templates, then \
         migrate.",
        Some (Diagnostic.file ~line:2 ~column:27 "shop/bar/lfm.json") );
      ( "data/title.json would become the top-level key title, which is one of lfm's own keys.",
        "Rename it to data/titleData.json, and .data.title to .data.titleData in the templates, \
         then migrate.",
        Some (Diagnostic.file ~line:1 ~column:1 "shop/bar/data/title.json") );
    ]
  && show p.config = {|{"offer":1,"offersData":2,"titles":[]}|}

let%test "a data file that repeats an inline data key is migrate.config" =
  said (go ~data:[ ("shop/bar/data/price.json", "1") ] {|{"data": {"price": 2}}|})
  = [ "shop/bar/data/price.json and data.price in lfm.json both set price." ]

let%test "rule levels: a renamed rule under its new ID, a fixed rule's level dropped" =
  let fixed = Rule.define "test.migrate-fixed" ~fixed:true "Only for this test." in
  let now = Rule.define "test.migrate-now" "Only for this test." in
  Rule.rename "test.migrate-then" now;
  ignore fixed;
  show
    (go
       {|{"build": {"validation": {"rules": {"test.migrate-fixed": "error", "test.migrate-then": "error", "test.nothing": "off"}}}}|})
      .config
  = {|{"rules":{"test.migrate-now":"error","test.nothing":"off"}}|}

let%test "deliverable fields lfm has no place for, and Go keys it never had, are migrate.config" =
  let p =
    go
      {|{"deliverables": {"book": {"kind": "fiction", "author": "A", "isbn": {}}, "poster": {}},
"build": {"cache": true, "validation": {"strict": true}}, "theme": "dark", "data": 3}|}
  in
  said p
  = [
      "deliverables.book.kind moved to the Kind line of deliverables/book/concept.md.";
      "deliverables.book.isbn has no place in lfm, whose book takes sell, path, offer, language, \
       description, version, author and stores.";
      "deliverables.poster is no kind of deliverable lfm makes.";
      "build.cache is not a Go lfm build setting, and lfm has no place for it.";
      "build.validation.strict is not a Go lfm build setting, and lfm has no place for it.";
      "theme is not a Go lfm key, so the new config has no place for it.";
      "data is not an object of named values.";
    ]
  && show p.config = {|{"deliverables":{"book":{"author":"A"}}}|}

let%test "new_path: where a Go template's path reads from now" =
  new_path [ "data"; "calc"; "rows" ] = Some [ "calc"; "rows" ]
  && new_path [ "data"; "commerce"; "offers"; "a"; "price" ] = Some [ "offers"; "a"; "price" ]
  && new_path [ "data"; "commerce"; "offers"; "a"; "checkoutUrlKey" ] = None
  && new_path [ "data"; "commerce"; "note" ] = Some [ "commerce"; "note" ]
  && new_path [ "data"; "offers" ] = None
  && new_path [ "build"; "validation"; "rules" ] = Some [ "rules" ]
  && new_path [ "urls"; "checkout" ] = None
  && new_path [ "build"; "browserData" ] = None
  && new_path [ "title" ] = Some [ "title" ]

let%fixture j text = match Json.of_string text with Ok v -> v | Error e -> failwith e

(* Merging a root with a page's own, as lfm compile does, without url. *)
let%fixture merged root own =
  let cfg file v =
    match Lfm_site.Config.parse ~file (Json.to_string v) with Ok c -> c | Error _ -> failwith file
  in
  match
    Lfm_site.Config.to_json
      (Lfm_site.Config.merge ~root:(cfg "lfm-root.json" root) ~page:(cfg "lfm.json" own))
  with
  | `Assoc l -> `Assoc (List.filter (fun (k, _) -> k <> "url") l)
  | v -> v

let%test "a site's root holds what every page shares exactly; each page keeps its own" =
  let a =
    j
      {|{"title":"A","url":"https://x.de/a/","language":"de","offers":{"m":{"sku":"m","checkout":"https://b/1"},"n":{"sku":"n"}},"socialImage":{"src":"a.jpg","alt":"Bild"},"rules":{"x.a":"error","x.b":"off"},"copyBans":[1],"faq":[1,2]}|}
  and b =
    j
      {|{"title":"B","url":"https://x.de/b/","language":"de","offers":{"m":{"sku":"m","checkout":"https://b/2"},"n":{"sku":"n"}},"socialImage":{"alt":"Bild","src":"b.jpg"},"rules":{"x.b":"off","x.a":"error","x.c":"warn"},"copyBans":[1,2],"faq":[1,2]}|}
  in
  let s = site ~base_url:"https://x.de/" [ a; b ] in
  show s.root
  = {|{"url":"https://x.de/","language":"de","offers":{"n":{"sku":"n"}},"socialImage":{"alt":"Bild"},"rules":{"x.a":"error","x.b":"off"},"faq":[1,2]}|}
  && List.map show s.pages
     = [
         {|{"title":"A","offers":{"m":{"sku":"m","checkout":"https://b/1"}},"socialImage":{"src":"a.jpg"},"copyBans":[1]}|};
         {|{"title":"B","offers":{"m":{"sku":"m","checkout":"https://b/2"}},"socialImage":{"src":"b.jpg"},"rules":{"x.c":"warn"},"copyBans":[1,2]}|};
       ]
  &&
  (* The root merged with each page gives the page back, but for url. *)
  List.for_all2
    (fun orig own ->
      same (merged s.root own)
        (match orig with `Assoc l -> `Assoc (List.filter (fun (k, _) -> k <> "url") l) | v -> v))
    [ a; b ] s.pages

let%test "a site of one page: the root takes everything, the page keeps nothing" =
  let s = site ~base_url:"https://x.de/" [ j {|{"url":"https://x.de/","title":"T"}|} ] in
  show s.root = {|{"url":"https://x.de/","title":"T"}|} && List.map show s.pages = [ "{}" ]

(* The owner's Go projects, where this machine has them: every lfm.json maps, and only genuine
   problems are findings. *)
let%fixture real_projects () =
  let home = Option.value ~default:"" (Sys.getenv_opt "HOME") in
  List.filter_map
    (fun repo ->
      let pages = Filename.concat home ("projects/github.com/Anonyfox/" ^ repo ^ "/pages") in
      if not (Sys.file_exists pages) then None
      else
        (* Pages sit up to four folders deep (group/page/qa/copy); what a page holds besides its
           config is not walked. *)
        let skip =
          [
            "assets";
            "output";
            "distribution";
            "deliverables";
            "public";
            "research";
            "node_modules";
            "data";
            "partials";
          ]
        in
        let rec walk depth d =
          List.concat_map
            (fun n ->
              let p = Filename.concat d n in
              if n = "lfm.json" then [ p ]
              else if
                depth < 4
                && (not (List.mem n skip))
                && n.[0] <> '.'
                && try Sys.is_directory p with Sys_error _ -> false
              then walk (depth + 1) p
              else [])
            (Fs.entries d)
        in
        Some (walk 0 pages))
    [ "gastrorocket-horizon"; "gastrorocket-shop" ]

let%test
    "every real Go lfm.json of horizon and the shop maps to a valid config, and each repo to a \
     site [budget 400ms: 49 configs and 90 data files read, parsed and schema-checked]" =
  let read f = match Fs.read f with Some t -> src f t | None -> failwith f in
  List.for_all
    (fun files ->
      let pages =
        List.map
          (fun f ->
            let dir = Filename.concat (Filename.dirname f) "data" in
            let data =
              List.filter_map
                (fun n ->
                  if Filename.check_suffix n ".json" then
                    Some (Filename.concat dir n, read (Filename.concat dir n))
                  else None)
                (Fs.entries dir)
            in
            (f, page ~file:f (read f) ~data))
          files
      in
      let valid (f, p) =
        (* The only genuine problems are data keys named like lfm's own (horizon's data.offers). *)
        List.for_all
          (fun (d : Diagnostic.t) -> Text.contains d.message "would become the top-level key")
          p.findings
        &&
        match Lfm_site.Config.parse ~file:f (Json.to_string p.config) with
        | Ok c ->
            List.for_all
              (fun (d : Diagnostic.t) -> d.severity <> Severity.Error)
              (Schema.validate ~site:false c @ Schema.retired c)
        | Error _ -> false
      in
      let configs = List.map (fun (_, p) -> p.config) pages in
      let s = site ~base_url:"https://example.de/" configs in
      List.for_all valid pages
      && List.for_all2
           (fun c own ->
             same (merged s.root own)
               (match c with
               | `Assoc l -> `Assoc (List.filter (fun (k, _) -> k <> "url") l)
               | v -> v))
           configs s.pages)
    (real_projects ())
