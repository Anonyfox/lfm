open Lfm_site

(* ── Config strings: where each was written, and the set an external link must come from ── *)

(* Per page, each config string and the folders of the files that supplied it (5.4); and every string
   in the site's config, the only external links a page may print (section 4). *)
let config_strings (loaded : Model.page_in list) =
  let per_page = Hashtbl.create 64 and declared = Hashtbl.create 256 in
  List.iter
    (fun (l : Model.page_in) ->
      let strings = Hashtbl.create 32 in
      let rec walk (c : Config.t) =
        match c.value with
        | String s ->
            Hashtbl.replace declared s ();
            let d = Filename.dirname c.origin.file in
            let prev = Option.value ~default:[] (Hashtbl.find_opt strings s) in
            if not (List.mem d prev) then Hashtbl.replace strings s (prev @ [ d ])
        | Array l -> List.iter walk l
        | Object l -> List.iter (fun (_, (m : Config.member)) -> walk m.v) l
        | _ -> ()
      in
      walk l.config;
      Hashtbl.replace per_page l.page.path strings)
    loaded;
  let dirs path s =
    match Hashtbl.find_opt per_page path with
    | Some strings -> Option.value ~default:[] (Hashtbl.find_opt strings s)
    | None -> []
  in
  (dirs, Hashtbl.mem declared)

(* ── Pieces of the compile, each on its own inputs ── *)

(* Every page's config, in scope or not (site.pages and links need all): the errors, each page with
   its effective config, and what each page's lfm.json says itself, by path (limits are judged on
   it). Without its root no page has an effective config: each reports only its own file's errors,
   and the root's are reported once. *)
let load_configs ?profile ~selected ~par ~root_errs ~root_cfg pages =
  let configs =
    Lfm_par.map par
      (fun p ->
        match (root_errs, Project.page_config ?profile ~root:root_cfg p) with
        | [], r -> (p, r)
        | _, Ok _ -> (p, Error [])
        | _, (Error _ as e) -> (p, e))
      pages
  in
  let errors =
    List.concat_map (fun (p, r) -> match r with Error ds when selected p -> ds | _ -> []) configs
  in
  let loaded =
    List.filter_map
      (fun ((page : Discover.page), r) ->
        Result.to_option
          (Result.map (fun (l : Project.loaded) -> ({ Model.page; config = l.effective }, l.own)) r))
      configs
  in
  let own = Hashtbl.create 64 in
  List.iter (fun ((l : Model.page_in), o) -> Hashtbl.replace own l.page.path o) loaded;
  (errors, List.map fst loaded, own)

(* What each page's config sets for the checks, read once, by its template. An offer or a copy
   policy the root declares is reported once, not once per page. *)
let settings_of ~in_scope (loaded : Model.page_in list) =
  let t = Hashtbl.create 64 and found = ref [] in
  List.iter
    (fun (l : Model.page_in) ->
      let s, ds = Settings.of_config l.config in
      if in_scope l.page then found := List.rev_append ds !found;
      Hashtbl.replace t (Discover.template l.page) s)
    loaded;
  ( (fun f -> Option.value ~default:Settings.none (Hashtbl.find_opt t f)),
    List.sort_uniq compare !found )

(* A partial swap must not take another product's folder. Reserve the paths
   from config without having to render those other products. *)
let reserved_paths ~selected loaded =
  List.concat_map
    (fun (l : Model.page_in) ->
      let all = selected l.page && l.page.products = [] in
      if all then []
      else
        match Config.get l.config [ "deliverables" ] with
        | Some { value = Object entries; _ } ->
            List.filter_map
              (fun (id, (m : Config.member)) ->
                if List.mem id l.page.products then None
                else
                  match
                    (Lfm_deliver.Kind.of_id id, Config.get m.v [ "path" ], Config.get m.v [ "sell" ])
                  with
                  | _, _, Some { value = String ("shops" | "bundle"); _ } -> None
                  | Some kind, Some { value = String path; _ }, _ -> Some (path, kind, l.page.path)
                  | _ -> None)
              entries
        | _ -> [])
    loaded

(* Product checks see the complete template model. Only their own config
   entries contribute schema and secret findings, including bundled units. *)
let product_configs (products : Lfm_deliver.Product.t list) ~in_scope loaded =
  List.filter_map
    (fun (l : Model.page_in) ->
      if in_scope l.page then None
      else
        let ids =
          List.filter_map
            (fun (t : Lfm_deliver.Product.t) -> if l.page.path = t.page then Some t.id else None)
            products
        in
        if ids = [] then None
        else
          match l.config.value with
          | Object fields ->
              let fields =
                List.filter_map
                  (fun (k, (m : Config.member)) ->
                    match (k, m.v.value) with
                    | "deliverables", Object entries ->
                        let entries = List.filter (fun (id, _) -> List.mem id ids) entries in
                        Some (k, { m with v = { m.v with value = Object entries } })
                    | ("language" | "seller" | "title" | "deliverables"), _ -> Some (k, m)
                    | _ -> None)
                  fields
              in
              Some { l.config with value = Object fields }
          | _ -> None)
    loaded

(* Each built page's concept, by template: what concept.fidelity holds it to. The starter page lfm
   init wrote has nothing to hold yet. *)
let concepts_of (briefs : Brief.page list) =
  let t = Hashtbl.create 16 in
  List.iter
    (fun (b : Brief.page) ->
      match b.concept with
      | Some s when not b.starter ->
          Hashtbl.replace t
            (Filename.concat b.dir "page.html")
            {
              Lfm_check.Page.colors = s.colors;
              families = s.families;
              imagery = s.imagery;
              images = s.images;
              use = s.use;
              avoid = s.avoid;
              spine =
                List.map
                  (fun (p : Lfm_concept.Concept_check.plan) ->
                    {
                      Lfm_check.Page.media = p.media;
                      moment = p.moment;
                      interaction = p.interaction;
                    })
                  s.spine;
            }
      | _ -> ())
    briefs;
  Hashtbl.find_opt t

(* Each page's own URL, by template, when the site has one: what its canonical must say. *)
let urls_of pages =
  let t = Hashtbl.create 64 in
  List.iter
    (fun ((p : Discover.page), v) ->
      match v with
      | Lfm_tmpl.Value.Map fields -> (
          match List.assoc_opt "url" fields with
          | Some (Lfm_tmpl.Value.Str u) when String.starts_with ~prefix:"http" u ->
              Hashtbl.replace t (Discover.template p) u
          | _ -> ())
      | _ -> ())
    pages;
  Hashtbl.find_opt t
