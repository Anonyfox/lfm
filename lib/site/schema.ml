open Lfm_base

type key = { name : string; doc : string; default : Lfm_base.Json.t option }

type kind =
  | String_k
  | Bool_k
  | One_of of string list
  | Base_url  (** The site's base URL: https, a host, a path at most; no query or fragment. *)
  | Https_url  (** Any absolute https URL, a query and fragment allowed (a checkout link). *)
  | Count  (** A whole number, zero or more. *)
  | Day_k  (** A calendar day, [YYYY-MM-DD]. *)
  | Level_map  (** A map of rule ID to off, warn or error. *)
  | Object_k of (string * kind) list  (** Known fields; others are an error. *)
  | Products of (string * kind) list
      (** Like {!Object_k}, and each field may come again as [<field>-<name>]: a page's
          deliverables, several of one kind. *)
  | Map_of of kind
  | Url_map of kind  (** A map keyed by https URL prefixes. *)
  | Path_map of kind  (** A map keyed by folder paths of the site: [/docs/]. *)
  | List_of of kind
  | Any

let offer =
  Object_k
    [
      ("sku", String_k);
      ("name", String_k);
      ("checkout", Https_url);
      ("price", Object_k [ ("amountMinor", Count); ("currency", String_k) ]);
      ("stripe", Any);
    ]

(* The paper sizes a printable is made in (rewrite/printable.md 5). *)
let papers = [ "a4"; "letter"; "a5"; "half-letter"; "tablet" ]

(* How every deliverable sells (rewrite/bundle.md 1): its own keys come after these. *)
let selling_with sells =
  [
    ("sell", One_of sells);
    ("path", String_k);
    ("offer", String_k);
    ("language", String_k);
    ("description", String_k);
  ]

let selling = selling_with [ "page"; "shops"; "bundle"; "free" ]

let printable =
  Object_k
    ([
       ("name", String_k);
       ("papers", List_of (One_of papers));
       ("variants", Map_of (List_of String_k));
       ("version", String_k);
     ]
    @ selling)

(* A book (rewrite/book.md): what the plan in its concept does not hold. Its title, kind and
   language live in deliverables/book/concept.md. *)
let book =
  Object_k
    (selling
    @ [
        ("version", String_k);
        ("author", String_k);
        ( "stores",
          List_of
            (One_of
               [
                 "kdp";
                 "apple";
                 "google";
                 "kobo";
                 "tolino";
                 "barnes-noble";
                 "draft2digital";
                 "ingramspark";
                 "lulu";
                 "etsy";
                 "gumroad";
                 "payhip";
               ]) );
      ])

(* A spreadsheet (rewrite/spreadsheet.md 3): its editions, sheets and datasets live in
   deliverables/spreadsheet/workbook.json; [sheets] maps an edition key, or [<key>-example], to its
   Google Sheets master. *)
let spreadsheet = Object_k (selling @ [ ("version", String_k); ("sheets", Map_of String_k) ])

(* A set of editable documents (rewrite/document.md 3): its documents live in
   deliverables/document/<lang>/<key>.md; [papers] maps a language to its papers (a language it
   leaves out takes its default);
   [docs] maps "<lang>/<key>" to its Google Docs master. *)
let document =
  Object_k
    (selling
    @ [
        ("version", String_k);
        ("papers", Map_of (List_of (One_of [ "a4"; "letter" ])));
        ("docs", Map_of String_k);
      ])

(* A set of slide decks (rewrite/deck.md 3): its decks live in deliverables/deck/<lang>/<key>.md;
   [papers] maps a language to the papers its notes and quiz sheets print on; [slides] maps
   "<lang>/<key>" to its Google Slides master. *)
let deck =
  Object_k
    (selling
    @ [
        ("version", String_k);
        ("papers", Map_of (List_of (One_of [ "a4"; "letter" ])));
        ("slides", Map_of String_k);
      ])

(* A paper (rewrite/paper.md 3): its article lives in deliverables/paper/paper.md; [style] is the
   citation style, [paper] the paper size (by the language without it), [columns] 1 or 2, [review]
   numbers the lines for a review copy. *)
let paper =
  Object_k
    (selling_with [ "page"; "bundle"; "free" ]
    @ [
        ("version", String_k);
        ("style", One_of [ "apa"; "ieee"; "vancouver"; "chicago"; "nature" ]);
        ("paper", One_of [ "a4"; "letter" ]);
        ("columns", Count);
        ("review", Bool_k);
      ])

(* A bundle (rewrite/bundle.md 3): the deliverables it holds, by kind on this page or by
   "<page path>/<kind>" on another; a bundle is never inside another. *)
let bundle =
  Object_k
    [
      ("name", String_k);
      ("units", List_of String_k);
      ("sell", One_of [ "page"; "shops"; "free" ]);
      ("path", String_k);
      ("offer", String_k);
      ("language", String_k);
      ("version", String_k);
      ("description", String_k);
    ]

(* The keys lfm itself reads by name, spelled once. *)
module Key = struct
  let url = "url"
  let link_params = "linkParams"
  let mounts = "mounts"
  let feed = "feed"
  let trailing_slash = "trailingSlash"
  let assets = "assets"
  let pages = "pages"
  let updated = "updated"
  let translation_key = "translationKey"
end

let spec =
  [
    ("title", String_k, "The page title: browser tab, search results, share previews.");
    ("description", String_k, "One sentence for search results and share previews.");
    ( Key.url,
      Base_url,
      "The site's base URL (https, absolute); a page's URL is the base plus its path." );
    ("language", String_k, "The page's language as a BCP 47 tag, such as en or de-AT.");
    ( Key.updated,
      Day_k,
      "The day the page's content last changed for its readers (YYYY-MM-DD): its sitemap lastmod \
       and page.updated. Only a page's own lfm.json sets it." );
    ( Key.feed,
      Bool_k,
      "true writes an Atom feed of this page's child pages, newest updated first, at feed.xml \
       beside it, and links it from the page's head. Every child needs updated." );
    ( Key.translation_key,
      String_k,
      "The same name on each language version of one page: lfm links them for search engines \
       (hreflang) and lists them in page.translations. Only a page's own lfm.json sets it." );
    ( Key.trailing_slash,
      Bool_k,
      "The site's URL style: true for /pricing/ (default), false for /pricing." );
    ( Key.assets,
      One_of [ "dynamic"; "compact"; "efficient" ],
      "Bundling: dynamic (default), compact (one file per page) or efficient (no inlining)." );
    ( "intensity",
      One_of (List.map Intensity.to_string Intensity.all),
      "How rich every section of the page must be: restrained, balanced or immersive; pages only \
       raise it." );
    ( "offers",
      Map_of offer,
      "Named offers: sku, name, checkout URL, price {amountMinor, currency}, Stripe snapshot." );
    ("social", Object_k [ ("x", String_k) ], "Social accounts, such as the X handle.");
    ( "socialImage",
      Object_k [ ("src", String_k); ("alt", String_k) ],
      "The share image: a 1200×630 image or an SVG template, and its description." );
    ( "seller",
      Object_k [ ("name", String_k); ("imprint", String_k) ],
      "Who sells: printed in deliverables and download pages." );
    ( "jsonld",
      Any,
      "Structured data emitted into <head>; its strings are templates, so a value can read page \
       and site." );
    ( Key.mounts,
      Path_map (Object_k [ ("folder", String_k); ("sitemap", String_k) ]),
      "Paths of the host lfm does not build: {\"/docs/\": {\"folder\": \"../docs/dist\"}} ships a \
       folder there as it is, its pages linked and in the sitemap; {\"/app/\": {\"sitemap\": \
       \"/app/sitemap.xml\"}} is a route another server answers, its sitemap in robots.txt." );
    ( Key.link_params,
      Url_map (Map_of String_k),
      "Query parameters added to every link that starts with a URL prefix, before the checks: \
       {\"https://shop.example/\": {\"src\": \"{{ page.path }}\"}}; values are templates, and a \
       parameter the link already has stays." );
    ( "budgets",
      Map_of Count,
      "Size limits in KiB and counts (imageKiB, cssKiB, jsKiB, …); the byte budgets' defaults \
       follow intensity; pages only lower them." );
    ("rules", Level_map, "Rule levels by ID: off, warn or error; pages only raise them.");
    ("copyBans", List_of Any, "Banned phrases or patterns, each with a severity.");
    ("copyRequires", List_of Any, "Required phrases or snippets with counts.");
    ("copyAllow", List_of Any, "Justified exceptions to copy rules, each with a reason.");
    ( "deliverables",
      Products
        [
          ("printable", printable);
          ("book", book);
          ("spreadsheet", spreadsheet);
          ("document", document);
          ("deck", deck);
          ("paper", paper);
          ("bundle", bundle);
        ],
      "What the page sells besides itself: book, printable, spreadsheet, document, deck, paper, \
       bundle." );
  ]

(* What lfm uses while the config leaves a key out. *)
let defaults =
  [
    ("intensity", `String (Intensity.to_string Intensity.Restrained));
    (Key.trailing_slash, `Bool true);
    (Key.assets, `String "dynamic");
  ]

let keys =
  List.map (fun (name, _, doc) -> { name; doc; default = List.assoc_opt name defaults }) spec

(* A field of an object, or of products by its kind: [printable-cheat-sheet] is a [printable]. *)
let product_field fields k =
  match List.assoc_opt k fields with
  | Some kd -> Some kd
  | None ->
      List.find_map
        (fun (f, kd) ->
          let p = f ^ "-" in
          if String.starts_with ~prefix:p k && String.length k > String.length p then Some kd
          else None)
        fields

(* What a value of a kind looks like, for people reading lfm config. *)
let rec shape = function
  | String_k -> "text"
  | Bool_k -> "true or false"
  | One_of l -> String.concat " | " l
  | Base_url -> "the site's https base URL"
  | Https_url -> "an https URL"
  | Count -> "a whole number"
  | Day_k -> "a date, YYYY-MM-DD"
  | Level_map -> "rule IDs to off, warn or error"
  | Object_k fields | Products fields -> "{ " ^ String.concat ", " (List.map fst fields) ^ " }"
  | Map_of k -> "names to " ^ shape k
  | Url_map k -> "https URL prefixes to " ^ shape k
  | Path_map k -> "folder paths such as /docs/ to " ^ shape k
  | List_of k -> "a list of " ^ shape k
  | Any -> "any JSON"

(* What a nested key means, where its top-level key's line does not say it; [*] is any one segment.
   The longest pattern that matches a key speaks for it. *)
let nested =
  [
    ( "deliverables.bundle",
      "Two or more deliverables sold together under one name, from this page or others of the \
       site: its name, units, sell, path and offer." );
    ( "deliverables.bundle.units",
      "The deliverables it holds, in the order buyers see them: a kind of this page (\"deck\") or \
       of another page (\"/guides/sourdough/book\"); every deliverable of the page without it." );
    ("deliverables.bundle.name", "Its name as buyers see it: what it is and what it holds.");
    ( "deliverables.bundle.sell",
      "page (an unlisted download page behind the checkout, the default), shops (one package with \
       every unit's files, listed in deliverables/bundle/listing.md) or free (a public page)." );
    ( "deliverables.*.sell",
      "How buyers get it: page (an unlisted download page behind the checkout; the default, except \
       a book's, which is shops), shops (a package for each shop), free (a public, indexed page \
       anyone downloads from, linked from the page) or bundle (only inside deliverables.bundle); a \
       paper has no shops." );
    ( "deliverables.*.path",
      "Its folder in the site: at least 16 lowercase letters, digits and single hyphens, \
       unguessable, when it sells on the page; a short readable name such as \
       \"sourdough-checklist\" when it is free." );
    ( "deliverables.*.offer",
      "The offer in offers that sells it, whose price its listing states; a free product has none."
    );
    ("deliverables.*.language", "Its language, when it is not the page's.");
    ( "deliverables.*.name",
      "Only a printable and a bundle are named here; every other product takes its name from its \
       own source: a spreadsheet's and a document set's or deck's concept.md, a book's concept, a \
       paper's title in paper.md." );
    ( "deliverables.*.description",
      "One or two sentences on what a free product holds and who it helps: its public page's \
       description in search results and shares." );
  ]

let doc path =
  let segs = String.split_on_char '.' path in
  let matches pat =
    let ps = String.split_on_char '.' pat in
    List.length ps = List.length segs && List.for_all2 (fun p s -> p = "*" || p = s) ps segs
  in
  let best =
    List.fold_left
      (fun acc (pat, d) ->
        if not (matches pat) then acc
        else
          let specific = List.length (List.filter (( <> ) "*") (String.split_on_char '.' pat)) in
          match acc with Some (n, _) when n >= specific -> acc | _ -> Some (specific, d))
      None nested
  in
  match best with
  | Some (_, d) -> Some d
  | None -> (
      match List.find_opt (fun (n, _, _) -> n = List.hd segs) spec with
      | Some (_, _, d) -> Some d
      | None -> None)

let describe path =
  match String.split_on_char '.' path with
  | [] -> None
  | top :: rest -> (
      match List.find_opt (fun (n, _, _) -> n = top) spec with
      | None -> None
      | Some (_, kind, top) ->
          let rec walk kind = function
            | [] -> Some kind
            | part :: more -> (
                match kind with
                | Object_k fields -> Option.bind (List.assoc_opt part fields) (fun k -> walk k more)
                | Products fields -> Option.bind (product_field fields part) (fun k -> walk k more)
                | Map_of k | Url_map k | Path_map k -> walk k more
                | Any -> Some Any
                | _ -> None)
          in
          Option.map
            (fun kind ->
              ( Option.value (doc path) ~default:top,
                match kind with
                | Object_k fields | Products fields -> List.map (fun (n, k) -> (n, shape k)) fields
                | k -> [ ("", shape k) ] ))
            (walk kind rest))

(* Keys that hold for the whole site, so in a site only lfm-root.json sets them. *)
let site_wide = [ Key.url; Key.trailing_slash; Key.assets; Key.mounts ]

(* Keys that describe one page: in a site, lfm-root.json would give every page the same value. *)
let page_only = [ Key.updated; Key.translation_key; Key.feed ]

(* What lfm derives for every page from the folders: no config may set these. *)
let derived = [ "path"; "parent"; "children"; "ancestors"; "translations" ]
let required = [ "title"; "description"; "language" ]

let at (c : Config.t) rule message fix =
  Rule.report rule ~at:(Config.location c.origin) message ~fix

let rec check path kind (c : Config.t) =
  let bad what fix =
    [ at c Base_rules.config_invalid (Printf.sprintf "%s must be %s." path what) fix ]
  in
  match (kind, c.value) with
  | Any, _ -> []
  | String_k, String s when String.trim s = "" ->
      bad "a non-empty string" ("Give " ^ path ^ " a value, or remove the key.")
  | String_k, String _ -> []
  | String_k, _ -> bad "a string" "Quote the value."
  | Bool_k, Bool _ -> []
  | Bool_k, _ -> bad "true or false" "Write true or false, without quotes."
  | One_of opts, String s when List.mem s opts -> []
  | One_of opts, String s ->
      [
        at c Base_rules.config_invalid
          (Printf.sprintf "%s is %s, which is not one of %s." path (Text.quote s)
             (String.concat ", " opts))
          (match Fuzzy.closest s opts with
          | Some o -> Printf.sprintf "Did you mean %s?" (Text.quote o)
          | None -> "Use one of: " ^ String.concat ", " opts ^ ".");
      ]
  | One_of opts, _ -> bad ("one of " ^ String.concat ", " opts) "Write the value as a string."
  | (Base_url | Https_url), String s when String.exists Text.is_space s ->
      bad "a URL without spaces" "Remove the spaces and line breaks."
  | Base_url, String s when String.contains s '?' || String.contains s '#' ->
      (* Page URLs are the base plus a path: a query or fragment would sit in the middle of each. *)
      bad "a base URL without ? or #"
        "Keep only the scheme, host and path: https://example.com/docs."
  | ((Base_url | Https_url) as kind), String s -> (
      if String.starts_with ~prefix:"http://" s then
        bad "an https URL" ("Write " ^ "https://" ^ String.sub s 7 (String.length s - 7) ^ ".")
      else if not (String.starts_with ~prefix:"https://" s) then
        bad "an absolute https URL" "Write it like https://example.com/."
      else
        let rest = String.sub s 8 (String.length s - 8) in
        let cut = Option.value ~default:(String.length rest) (String.index_opt rest '/') in
        let host = String.sub rest 0 cut
        and path = String.sub rest cut (String.length rest - cut) in
        (* The host as browsers and lfm both read it: a name and an optional port, no user. *)
        let name, port =
          match String.rindex_opt host ':' with
          | Some i ->
              (String.sub host 0 i, Some (String.sub host (i + 1) (String.length host - i - 1)))
          | None -> (host, None)
        in
        let host_ok =
          name <> ""
          && String.for_all
               (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '.' | '-' -> true | _ -> false)
               name
          &&
          match port with
          | None -> true
          | Some p -> p <> "" && String.for_all (function '0' .. '9' -> true | _ -> false) p
        in
        (* A base URL's path is printed into every page's address: URL characters only. A
           checkout link may carry a query, but nothing a browser would rewrite (\) or that would
           need quoting in HTML. *)
        let path_ok =
          String.for_all
            (fun c ->
              match c with
              | 'a' .. 'z'
              | 'A' .. 'Z'
              | '0' .. '9'
              | '-' | '.' | '_' | '~' | '/' | '%' | '!' | '$' | '&' | '(' | ')' | '*' | '+' | ','
              | ';' | '=' | ':' | '@' ->
                  true
              | '?' | '#' | '\'' -> kind = Https_url
              | _ -> false)
            path
        in
        if not host_ok then
          bad "an https URL with a host name (and an optional port), no user"
            "Write it like https://example.com/."
        else if not path_ok then
          bad "a URL of URL characters only"
            "Percent-encode other characters (a space is %20), and write / rather than \\."
        else
          (* Last, as a browser reads it: a port past 65535, a malformed host. *)
          match Href.parse s with
          | Ok _ -> []
          | Error why -> bad ("a URL a browser reads: " ^ why) "Write it like https://example.com/."
      )
  | (Base_url | Https_url), _ ->
      bad "an absolute https URL" "Write it like \"https://example.com/\"."
  | Count, Int n when n >= 0 -> []
  | Count, Int _ -> bad "zero or more" "Use a non-negative number."
  | Count, _ -> bad "a whole number" "Write a whole number without quotes."
  | Day_k, String s when Day.parse s <> None -> []
  | Day_k, _ -> bad "a date written YYYY-MM-DD" "Write the day like \"2026-12-19\"."
  | Level_map, Object l ->
      List.concat_map
        (fun (k, (m : Config.member)) ->
          let unused fix =
            [
              Rule.report Site_rules.config_unused ~at:(Config.location m.key_origin)
                (Printf.sprintf "%s.%s names no rule lfm has." path k)
                ~fix;
            ]
          in
          let catalogue = "lfm rules lists every rule ID." in
          (match Result.map Rule.resolve (Rule_id.of_string k) with
            | Ok (Active r) when Rule.fixed r ->
                [
                  Rule.report Base_rules.config_invalid ~at:(Config.location m.key_origin)
                    (Printf.sprintf
                       "%s.%s cannot be set: research and concept rules hold every page to lfm's \
                        process."
                       path k)
                    ~fix:
                      (Printf.sprintf
                         "Remove the key and resolve what its findings name; lfm rules %s explains \
                          them."
                         k);
                ]
            | Ok (Active _) -> []
            | Ok (Renamed rs) ->
                let now = List.map (fun r -> Rule_id.to_string (Rule.id r)) rs in
                let names = Text.list_and now in
                let settable = List.filter (fun r -> not (Rule.fixed r)) rs in
                [
                  Rule.report Site_rules.config_unused ~at:(Config.location m.key_origin)
                    (Printf.sprintf "%s.%s is a former rule ID: lfm %s %s now." path k
                       (if List.length rs = 1 then "calls it" else "reports it as")
                       names)
                    ~fix:
                      (match settable with
                      | [] ->
                          Printf.sprintf
                            "Remove the key: %s holds every page to lfm's process, so config \
                             cannot set it."
                            names
                      | [ r ] -> Printf.sprintf "Write %s instead." (Rule_id.to_string (Rule.id r))
                      | rs ->
                          Printf.sprintf "Write %s instead, each at the level you want."
                            (Text.list_and (List.map (fun r -> Rule_id.to_string (Rule.id r)) rs)));
                ]
            | Ok (Retired why) -> unused ("Remove the key. " ^ why)
            | Ok Unknown ->
                let ids = List.map (fun r -> Rule_id.to_string (Rule.id r)) (Rule.catalogue ()) in
                unused
                  (match Fuzzy.closest ~max:3 k ids with
                  | Some r -> Printf.sprintf "Did you mean %s?" r
                  | None -> catalogue)
            | Error why ->
                [
                  at m.v Base_rules.config_invalid
                    (path ^ ": " ^ why)
                    "Use a rule ID such as design.eyebrows; lfm rules lists them.";
                ])
          @ check (path ^ "." ^ k) (One_of [ "off"; "warn"; "error" ]) m.v)
        l
  | Level_map, _ -> bad "a map of rule ID to off, warn or error" "Write {\"design.mono\": \"off\"}."
  | (Object_k fields | Products fields), Object l ->
      let field =
        match kind with Products _ -> product_field fields | _ -> fun k -> List.assoc_opt k fields
      in
      List.concat_map
        (fun (k, (m : Config.member)) ->
          match field k with
          | Some kd -> check (path ^ "." ^ k) kd m.v
          | None ->
              [
                Rule.report Base_rules.config_invalid ~at:(Config.location m.key_origin)
                  (Printf.sprintf "%s has no field %s." path k)
                  ~fix:
                    (match Fuzzy.closest k (List.map fst fields) with
                    | Some f -> Printf.sprintf "Did you mean %s?" f
                    | None -> (
                        (* A key lfm knows elsewhere says where its value lives here. *)
                        let generic =
                          String.concat "."
                            (List.mapi
                               (fun i s -> if i = 1 then "*" else s)
                               (String.split_on_char '.' (path ^ "." ^ k)))
                        in
                        match List.assoc_opt generic nested with
                        | Some d -> d
                        | None -> "Its fields are " ^ String.concat ", " (List.map fst fields) ^ "."
                        ));
              ])
        l
  | (Object_k _ | Products _), _ -> bad "an object" "Write it as { … }."
  | Map_of kd, Object l ->
      List.concat_map (fun (k, (m : Config.member)) -> check (path ^ "." ^ k) kd m.v) l
  | Map_of _, _ -> bad "an object of named entries" "Write it as {\"name\": { … }}."
  | Url_map kd, Object l ->
      List.concat_map
        (fun (k, (m : Config.member)) ->
          check
            (Printf.sprintf "%s key %s" path (Text.quote k))
            Https_url
            { value = String k; origin = m.key_origin }
          @ check (path ^ "." ^ k) kd m.v)
        l
  | Path_map kd, Object l ->
      List.concat_map
        (fun (k, (m : Config.member)) ->
          let ok =
            String.length k > 2
            && k.[0] = '/'
            && k.[String.length k - 1] = '/'
            && (not (String.contains k '?'))
            && (not (String.contains k '#'))
            && (not (List.mem ".." (String.split_on_char '/' k)))
            && not (String.starts_with ~prefix:"/_assets/" k)
          in
          (if ok then []
           else
             [
               Rule.report Base_rules.config_invalid ~at:(Config.location m.key_origin)
                 (Printf.sprintf "%s key %s must be a folder path of the site, such as /docs/." path
                    (Text.quote k))
                 ~fix:"Write it with a slash at each end, below the root and outside /_assets/.";
             ])
          @ check (path ^ "." ^ k) kd m.v)
        l
  | Path_map _, _ -> bad "an object of folder paths" "Write it as {\"/docs/\": { … }}."
  | Url_map _, _ ->
      bad "an object of URL prefixes" "Write it as {\"https://shop.example/\": { … }}."
  | List_of kd, Array l -> List.concat_map (check (path ^ "[]") kd) l
  | List_of _, _ -> bad "a list" "Write it as [ … ]."

let validate ?(metadata = true) ~site (c : Config.t) =
  match c.value with
  | Object l ->
      let present k = List.mem_assoc k l in
      List.concat_map
        (fun (k, (m : Config.member)) ->
          match List.find_opt (fun (n, _, _) -> n = k) spec with
          | Some (_, kd, _) -> check k kd m.v
          | None -> [])
        l
      @ List.filter_map
          (fun k ->
            if present k then None
            else
              Some
                (at c Base_rules.config_invalid
                   (Printf.sprintf "The config has no %s." k)
                   (Printf.sprintf "Add \"%s\" to lfm.json%s." k
                      (if site then " or lfm-root.json" else ""))))
          (if metadata then required @ if site then [] else [ Key.url ] else [])
  | _ -> []

(* A page's null removes an inherited key (Config.merge), so a limit the root sets would vanish: in
   the page's own file, a null for a limited key is loosening it. *)
let removed ~root ~own =
  let null (c : Config.t) = c.value = Null in
  let report (c : Config.t) path =
    let what =
      match path with
      | "copyBans" -> "the site's bans; pages only add to them"
      | "copyRequires" -> "the site's requirements; pages only add to them"
      | _ -> "the site's limit; pages only tighten it"
    in
    at c Site_rules.config_loosened
      (Printf.sprintf "%s is null here, which removes %s." path what)
      (Printf.sprintf "Remove %s from this lfm.json, or change it for every page in lfm-root.json."
         path)
  in
  List.concat_map
    (fun key ->
      match (Config.get root [ key ], Config.get own [ key ]) with
      | Some _, Some o when null o -> [ report o key ]
      | Some { value = Object rs; _ }, Some { value = Object os; _ } ->
          List.filter_map
            (fun (k, (m : Config.member)) ->
              if null m.v && List.mem_assoc k rs then Some (report m.v (key ^ "." ^ k)) else None)
            os
      | _ -> [])
    [ "budgets"; "rules"; "intensity"; "copyBans"; "copyRequires" ]

let tighten ~root ~own ~page =
  removed ~root ~own
  @
  let num (c : Config.t) = match c.value with Int i -> Some i | _ -> None in
  let str (c : Config.t) = match c.value with String s -> Some s | _ -> None in
  let rank opts v =
    let rec f i = function [] -> -1 | x :: r -> if x = v then i else f (i + 1) r in
    f 0 opts
  in
  let from_page (c : Config.t) = c.origin.source = Config.Page in
  (* The site's budgets after its intensity's defaults (section 14): a page that raises its
     intensity gets higher defaults, and that is no loosening; raising a budget past the site's
     effective one is. *)
  let root_level =
    Option.value ~default:Intensity.Restrained
      (Option.bind (Config.get root [ "intensity" ]) (fun c ->
           Option.bind (str c) Intensity.of_string))
  in
  let budgets =
    match Config.get page [ "budgets" ] with
    | Some { value = Object ps; _ } ->
        let rs =
          match Config.get root [ "budgets" ] with Some { value = Object rs; _ } -> rs | _ -> []
        in
        List.filter_map
          (fun (k, (pm : Config.member)) ->
            let site =
              match Option.bind (List.assoc_opt k rs) (fun (m : Config.member) -> num m.v) with
              | Some r -> Some r
              | None -> Intensity.budget root_level k
            in
            match (site, num pm.v) with
            | Some r, Some p when p > r && from_page pm.v ->
                Some
                  (at pm.v Site_rules.config_loosened
                     (Printf.sprintf
                        "budgets.%s is %d here, above the site's %d; pages only lower budgets." k p
                        r)
                     (Printf.sprintf "Use at most %d, or raise it for every page in lfm-root.json."
                        r))
            | _ -> None)
          ps
    | _ -> []
  in
  let levels =
    let order = [ "off"; "warn"; "error" ] in
    match (Config.get root [ "rules" ], Config.get page [ "rules" ]) with
    | Some { value = Object rs; _ }, Some { value = Object ps; _ } ->
        List.filter_map
          (fun (k, (pm : Config.member)) ->
            match
              (Option.bind (List.assoc_opt k rs) (fun (m : Config.member) -> str m.v), str pm.v)
            with
            | Some r, Some p when rank order p >= 0 && rank order p < rank order r && from_page pm.v
              ->
                Some
                  (at pm.v Site_rules.config_loosened
                     (Printf.sprintf
                        "rules.%s is %s here, below the site's %s; pages only raise rule levels." k
                        p r)
                     "Keep the site's level, justify the one finding instead, or change the level \
                      for every page in lfm-root.json.")
            | _ -> None)
          ps
    | _ -> []
  in
  let intensity =
    let level c = Option.bind (str c) Intensity.of_string in
    match
      (Option.bind (Config.get root [ "intensity" ]) level, Config.get page [ "intensity" ])
    with
    | Some r, Some pc when from_page pc -> (
        match level pc with
        | Some p when Intensity.compare p r < 0 ->
            let p = Intensity.to_string p and r = Intensity.to_string r in
            [
              at pc Site_rules.config_loosened
                (Printf.sprintf "intensity is %s here, below the site's %s; pages only raise it." p
                   r)
                (Printf.sprintf "Use %s or higher." r);
            ]
        | _ -> [])
    | _ -> []
  in
  (* A page's list replaces the site's (Config.merge): it must keep every entry the site sets. *)
  let lists =
    List.concat_map
      (fun (key, what) ->
        match (Config.get root [ key ], Config.get page [ key ]) with
        | Some { value = Array rs; _ }, Some ({ value = Array ps; _ } as pc) when from_page pc ->
            (* Entries compare as JSON values, whatever order their keys are written in. *)
            let rec canonical : Json.t -> Json.t = function
              | `Assoc l ->
                  `Assoc
                    (List.sort
                       (fun (a, _) (b, _) -> compare a b)
                       (List.map (fun (k, v) -> (k, canonical v)) l))
              | `List l -> `List (List.map canonical l)
              | v -> v
            in
            let entry c = canonical (Config.to_json c) in
            let mine = List.map entry ps in
            let missing = List.filter (fun r -> not (List.mem (entry r) mine)) rs in
            if missing = [] then []
            else
              [
                at pc Site_rules.config_loosened
                  (Printf.sprintf
                     "%s here leaves out %s of the site's %ss, such as %s; pages only add %ss." key
                     (if List.length missing = 1 then "one" else string_of_int (List.length missing))
                     what
                     (Json.to_string (Config.to_json (List.hd missing)))
                     what)
                  (Printf.sprintf
                     "Repeat the site's entries before this page's own, or change %s for every \
                      page in lfm-root.json."
                     key);
              ]
        | _ -> [])
      [ ("copyBans", "ban"); ("copyRequires", "requirement") ]
  in
  budgets @ levels @ intensity @ lists

(* Go lfm's keys (rewrite/migrate.md 4.2): each is answered with where it went, never read. *)
let retired_keys = [ "schemaVersion"; "data"; "urls"; "links"; "footer"; "build" ]

let retired (c : Config.t) =
  let report (m : Config.member) path where by_hand =
    Rule.report Site_rules.config_retired ~at:(Config.location m.key_origin)
      (Printf.sprintf "%s is Go lfm's config: %s." path where)
      ~fix:(Printf.sprintf "Run lfm migrate on the Go project, or %s." by_hand)
  in
  let moved m path k =
    report m path ("it moved to " ^ k) (Printf.sprintf "move the value to the top level as %s" k)
  in
  let build (m : Config.member) =
    let other (m : Config.member) path =
      report m path "lfm has no build settings" "remove the key"
    in
    match m.v.value with
    | Object (_ :: _ as l) ->
        List.concat_map
          (fun (k, (m : Config.member)) ->
            let path = "build." ^ k in
            match (k, m.v.value) with
            | "assets", _ ->
                [
                  report m path "lfm packs assets itself; the site's assets key sets the bundling"
                    "remove the key";
                ]
            | "browserData", _ ->
                [
                  report m path
                    "a script reads such data from a <script type=\"application/json\"> the \
                     template writes with {{ page.x | tojson }}"
                    "write that script into page.html and remove the key";
                ]
            | "validation", Object (_ :: _ as vs) ->
                List.map
                  (fun (k, (m : Config.member)) ->
                    let path = path ^ "." ^ k in
                    if List.mem k [ "rules"; "budgets"; "copyBans"; "copyRequires"; "copyAllow" ]
                    then moved m path k
                    else other m path)
                  vs
            | _ -> [ other m path ])
          l
    | _ -> [ other m "build" ]
  in
  match c.value with
  | Object l ->
      List.concat_map
        (fun (k, (m : Config.member)) ->
          match k with
          | "schemaVersion" -> [ report m k "lfm's config has no version" "remove the key" ]
          | "data" ->
              [
                report m k "each data.<key> is a top-level <key>, read as page.<key>"
                  "move each key up a level and read it as page.<key>";
              ]
          | "urls" ->
              [
                report m k
                  "external URLs live under a key of your own (lfm migrate uses externalLinks) and \
                   print from there; a page of the site is written as its path"
                  "move the external URLs to a key of your own, print them from page.<key>, write \
                   links to the site's pages as paths, and remove urls";
              ]
          | "links" ->
              [
                report m k "links are plain hrefs, checked against the site's pages"
                  "remove the key";
              ]
          | "footer" ->
              [
                report m k "the built-in footer is retired; a footer is a component in _shared/"
                  "write the footer as a component, call it from the page and remove the key";
              ]
          | "build" -> build m
          | _ -> [])
        l
  | _ -> []

let unused ~read (c : Config.t) =
  match c.value with
  | Object l ->
      List.filter_map
        (fun (k, (m : Config.member)) ->
          if List.exists (fun (n, _, _) -> n = k) spec || List.mem k retired_keys || read k then
            None
          else
            Some
              (Rule.report Site_rules.config_unused ~at:(Config.location m.key_origin)
                 (Printf.sprintf "%s is never read: no template uses it and lfm has no such key." k)
                 ~fix:
                   (match Fuzzy.closest k (List.map (fun (n, _, _) -> n) spec) with
                   | Some n ->
                       Printf.sprintf "Did you mean %s? Otherwise remove it, or read it as page.%s."
                         n k
                   | None -> Printf.sprintf "Remove it, or read it in a template as page.%s." k)))
        l
  | _ -> []

(* ── Tests ── *)

let%fixture cfg file s = match Config.parse ~file s with Ok c -> c | Error _ -> failwith s
let%fixture fixes ds = List.map (fun (d : Diagnostic.t) -> d.fix) ds

let%test "describe walks the schema: a nested key's fields, a leaf's shape, nothing for the unknown"
    =
  (match describe "deliverables.spreadsheet" with
    | Some (_, fields) ->
        List.assoc_opt "sell" fields = Some "page | shops | bundle | free"
        && List.assoc_opt "sheets" fields = Some "names to text"
    | None -> false)
  && describe "deliverables.spreadsheet.sell"
     |> Option.map snd
     = Some [ ("", "page | shops | bundle | free") ]
  && describe "offers.main.price" <> None
  && describe "deliverables.nothing" = None
  && describe "nothing" = None

let%test "types are checked at the value, required keys reported" =
  fixes
    (validate ~site:false
       (cfg "lfm.json"
          {|{"title":"T","description":"","url":"http://x.dev/","trailingSlash":"yes","assets":"compakt","budgets":{"cssKiB":"20"},"rules":{"config.unused":"of"},"offers":{"a":{"sku":"a","prize":1}}}|}))
  = [
      "Give description a value, or remove the key.";
      "Write https://x.dev/.";
      "Write true or false, without quotes.";
      "Did you mean \"compact\"?";
      "Write a whole number without quotes.";
      "Did you mean \"off\"?";
      "Did you mean price?";
      "Add \"language\" to lfm.json.";
    ]

let%test "updated is a real day written YYYY-MM-DD" =
  let fix v =
    fixes (validate ~metadata:false ~site:false (cfg "lfm.json" ({|{"updated":|} ^ v ^ "}")))
  in
  fix {|"2026-12-19"|} = []
  && List.for_all
       (fun v -> fix v = [ "Write the day like \"2026-12-19\"." ])
       [ {|"2026-02-30"|}; {|"19.12.2026"|}; {|"2026-12-19T10:00:00Z"|}; "20261219" ]

let%test "limits only tighten" =
  let root =
    cfg "lfm-root.json"
      {|{"budgets":{"cssKiB":20,"jsKiB":50},"rules":{"design.mono":"warn"},"intensity":"balanced"}|}
  in
  let own =
    cfg "a/lfm.json"
      {|{"budgets":{"cssKiB":30,"jsKiB":10},"rules":{"design.mono":"off"},"intensity":"restrained"}|}
  in
  List.map
    (fun (d : Diagnostic.t) -> d.message)
    (tighten ~root ~own ~page:(Config.merge ~root ~page:own))
  = [
      "budgets.cssKiB is 30 here, above the site's 20; pages only lower budgets.";
      "rules.design.mono is off here, below the site's warn; pages only raise rule levels.";
      "intensity is restrained here, below the site's balanced; pages only raise it.";
    ]

let%test "a null cannot remove a limit" =
  let root =
    cfg "lfm-root.json"
      {|{"budgets":{"cssKiB":20},"rules":{"design.mono":"warn"},"intensity":"balanced"}|}
  in
  let msgs own =
    List.map
      (fun (d : Diagnostic.t) -> d.message)
      (tighten ~root ~own ~page:(Config.merge ~root ~page:own))
  in
  msgs (cfg "a/lfm.json" {|{"budgets":{"cssKiB":null},"rules":null,"intensity":null}|})
  = [
      "budgets.cssKiB is null here, which removes the site's limit; pages only tighten it.";
      "rules is null here, which removes the site's limit; pages only tighten it.";
      "intensity is null here, which removes the site's limit; pages only tighten it.";
    ]
  && msgs (cfg "a/lfm.json" {|{"budgets":{"jsKiB":null}}|}) = []

let%test "unused keys get the nearest lfm key" =
  fixes
    (unused
       ~read:(fun k -> k = "hero")
       (cfg "lfm.json" {|{"title":"T","hero":{},"descripton":"x","notes":"y"}|}))
  = [
      "Did you mean description? Otherwise remove it, or read it as page.descripton.";
      "Remove it, or read it in a template as page.notes.";
    ]

let%test "each Go key is config.retired at its key, saying where it went; never also unused" =
  let c =
    cfg "lfm.json"
      "{\"schemaVersion\": 1,\n\
       \"title\": \"T\",\n\
       \"data\": {\"a\": 1},\n\
       \"urls\": {},\n\
       \"links\": {},\n\
       \"footer\": false,\n\
       \"build\": {\"assets\": {}, \"browserData\": [\"data.a\"], \"validation\": {\"rules\": {}, \
       \"budgets\": {}, \"copyAllow\": [], \"extra\": 1}}}"
  in
  let ds = retired c in
  List.for_all
    (fun (d : Diagnostic.t) ->
      Rule_id.to_string d.rule = "config.retired"
      && String.starts_with ~prefix:"Run lfm migrate on the Go project, or " d.fix)
    ds
  && List.map
       (fun (d : Diagnostic.t) ->
         match d.location with Some { at = Some p; _ } -> p.line | _ -> 0)
       ds
     = [ 1; 3; 4; 5; 6; 7; 7; 7; 7; 7; 7 ]
  && List.map (fun (d : Diagnostic.t) -> d.message) ds
     = [
         "schemaVersion is Go lfm's config: lfm's config has no version.";
         "data is Go lfm's config: each data.<key> is a top-level <key>, read as page.<key>.";
         "urls is Go lfm's config: external URLs live under a key of your own (lfm migrate uses \
          externalLinks) and print from there; a page of the site is written as its path.";
         "links is Go lfm's config: links are plain hrefs, checked against the site's pages.";
         "footer is Go lfm's config: the built-in footer is retired; a footer is a component in \
          _shared/.";
         "build.assets is Go lfm's config: lfm packs assets itself; the site's assets key sets the \
          bundling.";
         "build.browserData is Go lfm's config: a script reads such data from a <script \
          type=\"application/json\"> the template writes with {{ page.x | tojson }}.";
         "build.validation.rules is Go lfm's config: it moved to rules.";
         "build.validation.budgets is Go lfm's config: it moved to budgets.";
         "build.validation.copyAllow is Go lfm's config: it moved to copyAllow.";
         "build.validation.extra is Go lfm's config: lfm has no build settings.";
       ]
  && unused ~read:(fun _ -> false) c = []

let%test "the new keys and an author's own build-like keys are not retired" =
  retired
    (cfg "lfm-root.json"
       {|{"rules":{"design.mono":"off"},"budgets":{"cssKiB":20},"builds":{},"dataset":[1],"offers":{}}|})
  = []

let%test "budgets are one level of counts" =
  let msgs src =
    List.map (fun (d : Diagnostic.t) -> d.message) (validate ~site:true (cfg "lfm.json" src))
  in
  let base = {|"title":"t","description":"d","language":"en"|} in
  msgs ("{" ^ base ^ {|,"budgets":{"cssKiB":20}}|}) = []
  && msgs ("{" ^ base ^ {|,"budgets":20}|}) = [ "budgets must be an object of named entries." ]
  && msgs ("{" ^ base ^ {|,"budgets":{"a":{"b":1}}}|}) = [ "budgets.a must be a whole number." ]

let%test "a fixed rule's level cannot be set, at the key that tries" =
  let r = Rule.define "test.schema-fixed" ~fixed:true "Only for this test." in
  let id = Rule_id.to_string (Rule.id r) in
  let msgs src =
    List.map (fun (d : Diagnostic.t) -> d.message) (validate ~site:true (cfg "lfm.json" src))
  in
  msgs (Printf.sprintf {|{"title":"t","description":"d","language":"en","rules":{"%s":"warn"}}|} id)
  = [
      Printf.sprintf
        "rules.%s cannot be set: research and concept rules hold every page to lfm's process." id;
    ]

let%test "rule levels name real rules; a base URL is scheme, host and path" =
  let msgs src =
    List.map (fun (d : Diagnostic.t) -> d.message) (validate ~site:true (cfg "lfm.json" src))
  in
  let base = {|"title":"t","description":"d","language":"en"|} in
  Rule.rename "config.formerly" Site_rules.config_unused;
  msgs ("{" ^ base ^ {|,"rules":{"config.unsed":"off"}}|})
  = [ "rules.config.unsed names no rule lfm has." ]
  && msgs ("{" ^ base ^ {|,"rules":{"config.formerly":"off"}}|})
     = [ "rules.config.formerly is a former rule ID: lfm calls it config.unused now." ]
  && msgs ("{" ^ base ^ {|,"rules":{"config.unused":"off"}}|}) = []
  && msgs ("{" ^ base ^ {|,"url":"https://x.dev/?a=1"}|})
     = [ "url must be a base URL without ? or #." ]
  && msgs ("{" ^ base ^ {|,"url":"https://x.dev/\tdocs"}|})
     = [ "url must be a URL without spaces." ]
  (* a checkout link is any https URL: a query is how payment links carry a promotion code *)
  && msgs
       ("{" ^ base
      ^ {|,"offers":{"a":{"sku":"a","checkout":"https://buy.stripe.com/x?prefilled_promo_code=Y#z"}}}|}
       )
     = []
  && msgs ("{" ^ base ^ {|,"offers":{"a":{"sku":"a","checkout":"http://buy.example/x"}}}|})
     = [ "offers.a.checkout must be an https URL." ]
  (* a host is a name and a port; a path is URL characters *)
  && List.for_all
       (fun u -> msgs ("{" ^ base ^ {|,"url":"|} ^ u ^ {|"}|}) <> [])
       [
         "https://:80";
         "https://user@host.dev";
         {|https://a.com\\b/docs|};
         "https://a.com/<x>";
         "https://x.dev:99999/";
       ]
  && msgs ("{" ^ base ^ {|,"url":"https://a-b.example.com:8443/docs/v2"}|}) = []

let%test "an invalid level is one finding; a base URL needs a host" =
  let root = cfg "lfm-root.json" {|{"rules":{"config.unused":"error"}}|} in
  let own = cfg "a/lfm.json" {|{"rules":{"config.unused":"warning"}}|} in
  tighten ~root ~own ~page:(Config.merge ~root ~page:own) = []
  && validate ~site:true
       (cfg "lfm.json" {|{"title":"t","description":"d","language":"en","url":"https:///docs"}|})
     <> []

let%test "a page's copyBans and copyRequires keep the site's entries" =
  let root =
    cfg "lfm-root.json"
      {|{"copyBans":[{"phrase":"a","severity":"error"},{"phrase":"b","severity":"error"}],"copyRequires":[{"phrase":"c","severity":"error"}]}|}
  in
  let msgs own =
    let own = cfg "a/lfm.json" own in
    List.map
      (fun (d : Diagnostic.t) -> d.message)
      (tighten ~root ~own ~page:(Config.merge ~root ~page:own))
  in
  msgs
    {|{"copyBans":[{"phrase":"a","severity":"error"},{"phrase":"b","severity":"error"},{"phrase":"d","severity":"warning"}]}|}
  = []
  && msgs {|{"copyBans":[{"severity":"error","phrase":"a"},{"phrase":"b","severity":"error"}]}|}
     = []
  && msgs {|{"copyBans":[{"phrase":"d","severity":"warning"}]}|}
     = [
         {|copyBans here leaves out 2 of the site's bans, such as {"phrase":"a","severity":"error"}; pages only add bans.|};
       ]
  && msgs {|{"copyRequires":null}|}
     = [
         "copyRequires is null here, which removes the site's requirements; pages only add to them.";
       ]

let%test "every default is a value its key accepts" =
  let base = {|"title":"T","description":"D","language":"en","url":"https://x.dev/"|} in
  List.for_all
    (fun (k, v) ->
      fixes
        (validate ~site:true
           (cfg "lfm.json" (Printf.sprintf "{%s,%S:%s}" base k (Lfm_base.Json.to_string v))))
      = [])
    defaults

let%test
    "a nested key has its own line; a kind's selling keys share one; others fall back to the top" =
  Option.map (fun d -> Text.contains d "free (a public") (doc "deliverables.paper.sell") = Some true
  && Option.map
       (fun d -> Text.contains d "/guides/sourdough/book")
       (doc "deliverables.bundle.units")
     = Some true
  && Option.map (fun d -> Text.contains d "listing.md") (doc "deliverables.bundle.sell") = Some true
  && doc "deliverables.paper.style" = doc "deliverables"
  && doc "nothing.here" = None

let%test "a key lfm knows for other products says where this one's value lives" =
  match
    fixes
      (validate ~site:false
         (cfg "lfm.json"
            {|{"deliverables":{"spreadsheet":{"name":"Budget"},"printable-x":{"name":"X"}}}|}))
  with
  | f :: _ -> Text.contains f "concept.md"
  | [] -> false

let%test
    "former rule IDs keep their key positions: a retired one says why, a renamed one names its \
     successors, and none suggests an unrelated setting" =
  Rule.retire "test.schema-gone" ~why:"It went.";
  let kept = Rule.define "test.schema-kept" ~severity:Severity.Warning "Kept." in
  let also = Rule.define "test.schema-also" ~severity:Severity.Warning "Also." in
  Rule.rename "test.schema-moved" kept;
  Rule.split "test.schema-split" [ kept; also ];
  let finding name =
    let src =
      Printf.sprintf {|{"title":"t","description":"d","language":"en","rules":{
  "%s":"off"}}|}
        name
    in
    match validate ~site:true (cfg "lfm.json" src) with
    | [ d ] when d.location = Some (Diagnostic.file ~line:2 ~column:3 "lfm.json") ->
        Some (Rule_id.to_string d.rule, d.message, d.fix)
    | _ -> None
  in
  let check_id name fix =
    finding name = Some ("config.unused", "rules." ^ name ^ " names no rule lfm has.", fix)
  in
  check_id "test.schema-gone" "Remove the key. It went."
  && finding "test.schema-moved"
     = Some
         ( "config.unused",
           "rules.test.schema-moved is a former rule ID: lfm calls it test.schema-kept now.",
           "Write test.schema-kept instead." )
  && finding "test.schema-split"
     = Some
         ( "config.unused",
           "rules.test.schema-split is a former rule ID: lfm reports it as test.schema-kept and \
            test.schema-also now.",
           "Write test.schema-kept and test.schema-also instead, each at the level you want." )
  && check_id "config.unsed" "Did you mean config.unused?"
