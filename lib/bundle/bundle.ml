open Lfm_base
module D = Lfm_deliver
module R = Bundle_rules
module C = Lfm_site.Config

let folder = "deliverables/bundle"

(* A unit as config names it: a kind of this page, or "<page path>/<kind>" of another. *)
let resolve s =
  match String.rindex_opt s '/' with
  | None -> (None, s)
  | Some 0 -> (Some "/", String.sub s 1 (String.length s - 1))
  | Some i -> (Some (String.sub s 0 i), String.sub s (i + 1) (String.length s - i - 1))

(* Every unit's files keep their names, except one an earlier unit already has: that one, and the
   links to it, go under the unit's kind, so no file shadows another. *)
let distinct units =
  let seen = Hashtbl.create 16 in
  List.map
    (fun (kind, (g : D.Goods.t)) ->
      let rename n =
        let n' = if Hashtbl.mem seen n then kind ^ "-" ^ n else n in
        Hashtbl.replace seen n' ();
        (n, n')
      in
      let files = List.map (fun (f : D.Goods.file) -> (f, rename f.name)) g.files in
      let served = List.map (fun (n, b) -> (rename n, b)) g.served in
      ( kind,
        {
          g with
          files = List.map (fun ((f : D.Goods.file), (_, n)) -> { f with name = n }) files;
          served = List.map (fun ((_, n), b) -> (n, b)) served;
          links =
            List.map
              (fun (l : D.Download.link) ->
                match List.assoc_opt l.url (List.map fst served) with
                | Some n -> { l with url = n }
                | None -> l)
              g.links;
        } ))
    units

(* The first listing image: every unit's cover side by side, 1400 px wide at most 860 high, on the
   frame shops show. *)
let hero (covers : (string * float) list) =
  let gap = 48. and n = List.length covers in
  let sum = List.fold_left (fun a (_, r) -> a +. r) 0. covers in
  let h = Float.min 860. (Float.fma (-.gap) (float_of_int (n - 1)) 1400. /. sum) in
  Printf.sprintf
    {|<!doctype html><html><head><meta charset="utf-8"><style>
html,body{margin:0;width:%dpx;height:%dpx;overflow:hidden}
body{display:flex;align-items:center;justify-content:center;gap:%.0fpx;background:#f4f2ee}
img{display:block;background:#fff;box-shadow:0 2px 6px rgba(0,0,0,.18),0 18px 40px rgba(0,0,0,.16)}
</style></head><body>%s</body></html>|}
    D.Painted.Frame.width D.Painted.Frame.height gap
    (String.concat ""
       (List.map
          (fun (url, r) ->
            Printf.sprintf {|<img src="%s" alt="" style="height:%.0fpx;width:%.0fpx">|}
              (Lfm_html.Html.escape_text url) h (h *. r))
          covers))

let png s = String.length s > 4 && String.sub s 0 4 = "\x89PNG"

let cover_url image =
  let jpg = D.Painted.Frame.page_url image in
  if png image then Filename.chop_suffix jpg ".jpg" ^ ".png" else jpg

(* The bundle's listing images: the covers together first, then each unit's own in turn, first
   ones first, so every unit shows before any shows twice. *)
let images (units : (string * D.Goods.t) list) =
  let covers = List.filter_map (fun (_, (g : D.Goods.t)) -> g.cover ()) units in
  let first, problem =
    if List.length covers < 2 then ([], None)
    else
      let html = hero (List.map (fun (c : D.Goods.cover) -> (cover_url c.image, c.ratio)) covers) in
      let files =
        List.map
          (fun (c : D.Goods.cover) ->
            { Lfm_native.Style.url = D.Painted.Frame.base ^ cover_url c.image; data = c.image })
          covers
      in
      match D.Painted.listing ~files [ ("01-bundle.jpg", html) ] with
      | Ok imgs -> (imgs, None)
      | Error why -> ([], Some why)
  in
  let rec rounds acc round =
    let next =
      List.concat_map
        (fun (kind, (g : D.Goods.t)) ->
          match List.nth_opt g.images round with Some i -> [ (kind, i) ] | None -> [])
        units
    in
    if next = [] then acc else rounds (acc @ next) (round + 1)
  in
  let theirs =
    List.mapi
      (fun n (kind, (i : D.Painted.image)) ->
        let rest =
          match String.index_opt i.name '-' with
          | Some k -> String.sub i.name (k + 1) (String.length i.name - k - 1)
          | None -> i.name
        in
        { i with name = Printf.sprintf "%02d-%s-%s" (List.length first + n + 1) kind rest })
      (rounds [] 0)
  in
  let all = first @ theirs in
  (List.filteri (fun k _ -> k < D.Painted.Frame.max_images) all, problem)

let assemble ~all ~local ~(find : string -> string -> D.Product.t option) ~id (c : D.Context.t) =
  let i = D.Context.input c id in
  let findings = ref [] in
  let add d = findings := d :: !findings in
  let error ~at message fix = add (Rule.report R.config ~at message ~fix) in
  let key k = Printf.sprintf "deliverables.%s.%s" id k in
  let settings, problems =
    D.Settings.read ~kind:"bundle" ~config:R.config ~sells:[ Page; Shops; Free ] i
  in
  List.iter add problems;
  let name = Option.value ~default:"" (D.Settings.string i "name") |> String.trim in
  if name = "" && i.config <> None then
    error ~at:(D.Settings.at i "name")
      (Printf.sprintf "deliverables.%s has no name." id)
      "Name it as buyers see it: what it is and what it holds, such as \"Starter Kit: deck and \
       handouts\".";
  (* ── Its units ── *)
  let named =
    match D.Settings.value i "units" with
    | Some { value = Array vs; _ } ->
        Some
          (List.filter_map
             (fun (v : C.t) ->
               match v.value with String s -> Some (s, C.location v.origin) | _ -> None)
             vs)
    | _ -> None
  in
  let sold (p : D.Product.t) = p.kind <> D.Kind.Bundle in
  let units =
    match named with
    | None ->
        (* Every product of the page, in the order lfm lists kinds. *)
        let rank (p : D.Product.t) =
          let rec at n = function
            | [] -> n
            | k :: _ when k = p.kind -> n
            | _ :: r -> at (n + 1) r
          in
          at 0 D.Kind.all
        in
        List.stable_sort (fun a b -> compare (rank a) (rank b)) (List.filter sold (all ()))
    | Some names ->
        let seen = Hashtbl.create 8 in
        List.filter_map
          (fun (s, at) ->
            if Hashtbl.mem seen s then None
            else (
              Hashtbl.replace seen s ();
              let page, unit = resolve s in
              let known =
                match D.Kind.of_id unit with Some k -> k <> D.Kind.Bundle | None -> false
              in
              let found =
                match page with
                | None -> Option.bind (local unit) (fun p -> if sold p then Some p else None)
                | Some path ->
                    Option.bind (find path unit) (fun p -> if sold p then Some p else None)
              in
              match found with
              | Some p -> Some p
              | None ->
                  error ~at
                    (if not known then
                       Printf.sprintf "%s names %s, which is no deliverable." (key "units")
                         (Text.quote s)
                     else
                       match page with
                       | None ->
                           Printf.sprintf "%s names %s, but this page has no deliverables/%s."
                             (key "units") unit unit
                       | Some path ->
                           Printf.sprintf "%s names %s, but the page %s has no deliverables/%s."
                             (key "units") (Text.quote s) path unit)
                    (Printf.sprintf
                       "Name a deliverable of this page by its folder (%s, or %s-<name> for \
                        another of a kind) or of another page as \"/<page>/<folder>\"."
                       (Text.list_or
                          (List.filter (( <> ) D.Kind.Bundle) D.Kind.all |> List.map D.Kind.name))
                       "printable");
                  None))
          names
  in
  if List.length units < 2 && i.config <> None then
    error ~at:(D.Settings.at i "units")
      (Printf.sprintf "deliverables.%s holds %d deliverable%s; a bundle needs two or more." id
         (List.length units)
         (if List.length units = 1 then "" else "s"))
      "Add a deliverable to the page or name one of another page in units, or remove the bundle.";
  (* ── Its goods, once every unit has its own ── *)
  let ready =
    List.filter_map (fun (p : D.Product.t) -> Option.map (fun g -> (p.id, g)) p.goods) units
  in
  let complete = List.length units >= 2 && List.length ready = List.length units && name <> "" in
  let lang = settings.lang in
  let parts = distinct ready in
  (* Each unit by its name, or by what it is when the bundle or another unit has that name. *)
  let label kind (g : D.Goods.t) =
    if g.name = name || List.exists (fun (k, (o : D.Goods.t)) -> k <> kind && o.name = g.name) parts
    then
      Option.value ~default:g.name
        (Option.bind (D.Kind.of_id kind) (fun k ->
             List.assoc_opt (D.Kind.name k) (D.Words.for_lang lang).kinds))
    else g.name
  in
  let labelled = List.map (fun (kind, g) -> (label kind g, g)) parts in
  let goods =
    if not complete then None
    else
      Some
        (D.Goods.v ~name ?version:(D.Settings.string i "version")
           ~byline:(Option.value ~default:"" i.seller)
           ~summary:(String.concat ", " (List.map fst labelled))
           ~facts:
             (List.map
                (fun (l, (g : D.Goods.t)) ->
                  l ^ if g.facts = [] then "" else ": " ^ String.concat "; " g.facts)
                labelled)
           ~parts:labelled [])
  in
  (* ── Shops: one package of every unit's files ── *)
  let distribution =
    match (settings.sell, goods) with
    | Shops, Some (g : D.Goods.t) ->
        let listing, _, problems =
          D.Shop_listing.read_all ?copy:i.copy ~dir:i.dir ~kind:"bundle" ~lang ~langs:[ lang ]
            ~shops:true ~offer:i.offer ()
        in
        List.iter add problems;
        let files = List.map (fun (f : D.Goods.file) -> (f.name, f.bytes)) (D.Goods.all_files g) in
        let slug = Slug.make ~max:60 ~fallback:"bundle" name in
        let groups =
          if List.length files <= D.Shops.etsy_files then []
          else
            List.map
              (fun (kind, (p : D.Goods.t)) ->
                (slug ^ "-" ^ kind ^ ".zip", List.map (fun (f : D.Goods.file) -> f.name) p.files))
              parts
        in
        let images, problem = images parts in
        Option.iter
          (fun why ->
            add
              (Rule.at Base_rules.internal
                 (Filename.concat i.dir D.Shop_listing.file)
                 ("lfm could not paint the bundle's covers together: " ^ why ^ ".")
                 ~fix:"Report it to lfm with the bundle: this is lfm's fault."))
          problem;
        let out, refused =
          D.Shops.pack
            ~file:(Filename.concat i.dir D.Shop_listing.file)
            {
              name;
              source = folder;
              listing;
              files;
              groups;
              images = List.map (fun (im : D.Painted.image) -> (im.name, im.jpeg)) images;
              facts = g.facts;
              external_links = [];
              notes = [];
              decide = [];
            }
        in
        List.iter add refused;
        out
    | _ -> []
  in
  ( D.Product.v c ~id ~kind:Bundle
      ~name:(if name = "" then "bundle" else name)
      ~settings ?goods ~distribution
      ~editions:
        (List.map
           (fun (p : D.Product.t) ->
             ( (match p.goods with Some g -> label p.id g | None -> p.name),
               List.length (match p.goods with Some g -> D.Goods.all_files g | None -> []) ))
           units)
      ?step:
        (if complete || List.length units < 2 then None
         else
           Some
             (Printf.sprintf "the bundle waits for %s: build %s first"
                (Text.list_and
                   (List.filter_map
                      (fun (p : D.Product.t) -> if p.goods = None then Some p.name else None)
                      units))
                (if List.length units - List.length ready = 1 then "it" else "them")))
      (List.rev !findings),
    units )

let product ~own ~find ~id c =
  assemble
    ~all:(fun () -> own)
    ~local:(fun id -> List.find_opt (fun (p : D.Product.t) -> p.id = id) own)
    ~find ~id c

let all ~own ~find c =
  let ids =
    List.filter_map (fun (id, k) -> if k = D.Kind.Bundle then Some id else None) (D.Context.ids c)
  in
  let made = List.map (fun id -> product ~own ~find ~id c) ids in
  let held = List.concat_map snd made in
  (* A deliverable sold only in a bundle that no bundle of the page holds sells nowhere. *)
  let unsold =
    List.filter_map
      (fun (p : D.Product.t) ->
        if p.sell <> Some D.Settings.Bundle || List.memq p held then None
        else
          Some
            (Rule.report R.config
               ~at:(D.Settings.at (D.Context.input c p.id) "sell")
               (if ids = [] then
                  Printf.sprintf
                    "deliverables.%s.sell is bundle, but lfm.json has no deliverables.bundle." p.id
                else Printf.sprintf "deliverables.%s.sell is bundle, but no bundle holds it." p.id)
               ~fix:
                 (if ids = [] then
                    Printf.sprintf
                      {|Add "bundle": {"name": "…", "path": "%s"} to deliverables, or sell it on its own (page, shops or free).|}
                      (D.Path.fresh ())
                  else "Add it to a bundle's units, or sell it on its own (page, shops or free).")))
      own
  in
  (List.map fst made, Lfm_check.Page.leveled (D.Context.levels c) unsold)

(* ── Tests ── *)

let%fixture ctx ?(page = "/") cfg =
  D.Context.v ~path:page ~config:(Result.get_ok (C.parse ~file:"lfm.json" cfg)) "site"

let%fixture unit ?(sell = D.Settings.Page) ?(files = [ "a.pdf" ]) ?(images = []) c kind name =
  D.Product.v c ~kind ~name
    ~settings:{ lang = "en"; sell; path = None }
    ~goods:
      (D.Goods.v ~name
         ~facts:[ name ^ " fact" ]
         ~images
         (List.map (fun f -> { D.Goods.name = f; bytes = f; label = f; note = "" }) files))
    []

let%fixture rules (ds : Diagnostic.t list) = List.map (fun (d : Diagnostic.t) -> d.message) ds

let%test "a bundle holds the page's deliverables, each unit's files under its name, none shadowed" =
  let c =
    ctx
      {|{"seller":{"name":"Fox"},"deliverables":{"bundle":{"name":"Kit","path":"b7m2x9q4w8e3r6t5y1u0"},"deck":{},"document":{}}}|}
  in
  let deck = unit c Deck "Briefing" ~files:[ "start.pdf"; "deck.zip" ]
  and doc = unit c Document "Handouts" ~files:[ "start.pdf"; "docs.zip" ] in
  match all ~own:[ doc; deck ] ~find:(fun _ _ -> None) c with
  | [ b ], [] ->
      b.findings = []
      && List.map fst b.output
         = [
             "b7m2x9q4w8e3r6t5y1u0/index.html";
             "b7m2x9q4w8e3r6t5y1u0/start.pdf";
             "b7m2x9q4w8e3r6t5y1u0/docs.zip";
             "b7m2x9q4w8e3r6t5y1u0/deck-start.pdf";
             "b7m2x9q4w8e3r6t5y1u0/deck.zip";
           ]
      && Text.contains (List.assoc "b7m2x9q4w8e3r6t5y1u0/index.html" b.output) "<h2>Handouts</h2>"
  | _ -> false

let%test "units may name a deliverable of another page; one the site lacks is an error at units" =
  let c =
    ctx
      {|{"seller":{"name":"Fox"},"deliverables":{"bundle":{"name":"All","sell":"free","path":"everything","units":["deck","/guides/book","/guides/paper"]}}}|}
  in
  let other = ctx ~page:"/guides" "{}" in
  let book = unit other Book "Guide" ~files:[ "guide.epub" ] in
  let deck = unit c Deck "Briefing" in
  match
    all ~own:[ deck ]
      ~find:(fun page kind -> if page = "/guides" && kind = "book" then Some book else None)
      c
  with
  | [ b ], [] ->
      rules b.findings
      = [
          "deliverables.bundle.units names \"/guides/paper\", but the page /guides has no \
           deliverables/paper.";
        ]
      && List.mem_assoc "everything/guide.epub" b.output
      && b.public <> None
  | _ -> false

let%test
    "without a bundle, a deliverable sold only in one is an error at its sell; a bundle of one, or \
     with no name, is one too" =
  let c = ctx {|{"deliverables":{"deck":{"sell":"bundle"}}}|} in
  let deck = unit ~sell:Bundle c Deck "Briefing" in
  let alone = all ~own:[ deck ] ~find:(fun _ _ -> None) c in
  let c1 =
    ctx
      {|{"seller":{"name":"Fox"},"deliverables":{"bundle":{"path":"b7m2x9q4w8e3r6t5y1u0"},"deck":{}}}|}
  in
  match (alone, all ~own:[ unit c1 Deck "Briefing" ] ~find:(fun _ _ -> None) c1) with
  | ([], [ d ]), ([ one ], _) ->
      Text.contains d.message "lfm.json has no deliverables.bundle"
      && List.length one.findings = 2
      && one.output = []
  | _ -> false

let%test "in shops: one package, a ZIP per unit past Etsy's five files, the units' images in turn" =
  let c =
    ctx {|{"seller":{"name":"Fox"},"deliverables":{"bundle":{"name":"Kit","sell":"shops"}}}|}
  in
  let img n = { D.Painted.name = n; jpeg = "\xff\xd8" ^ n } in
  let deck =
    unit c Deck "Briefing" ~files:[ "a.pdf"; "b.pdf"; "c.pdf" ]
      ~images:[ img "01-cover.jpg"; img "02-notes.jpg" ]
  and doc =
    unit c Document "Handouts" ~files:[ "d.pdf"; "e.pdf"; "f.pdf" ] ~images:[ img "01-first.jpg" ]
  in
  match all ~own:[ deck; doc ] ~find:(fun _ _ -> None) c with
  | [ b ], _ ->
      let names = List.map fst b.distribution in
      List.mem "bundle/images/01-document-first.jpg" names
      && List.mem "bundle/images/02-deck-cover.jpg" names
      && List.mem "bundle/images/03-deck-notes.jpg" names
      && List.mem "bundle/kit-deck.zip" names
      && List.mem "bundle/kit-document.zip" names
      && b.output = []
  | _ -> false

let%test "units named like the bundle go by what they are, in its language" =
  let c =
    ctx
      {|{"seller":{"name":"Fox"},"deliverables":{"bundle":{"name":"Kit","language":"de","path":"b7m2x9q4w8e3r6t5y1u0"}}}|}
  in
  match
    all
      ~own:[ unit c Deck "Kit" ~files:[ "a.zip" ]; unit c Document "Kit" ~files:[ "b.zip" ] ]
      ~find:(fun _ _ -> None)
      c
  with
  | [ b ], _ ->
      let page = List.assoc "b7m2x9q4w8e3r6t5y1u0/index.html" b.output in
      Text.contains page "<h2>Dokumente</h2>"
      && Text.contains page "<h2>Folien</h2>"
      && List.map fst b.editions = [ "Dokumente"; "Folien" ]
  | _ -> false
