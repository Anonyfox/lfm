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
let load_configs ~par ~root_errs ~root_cfg pages =
  let configs =
    Lfm_par.map par
      (fun p ->
        match (root_errs, Project.page_config ~root:root_cfg p) with
        | [], r -> (p, r)
        | _, Ok _ -> (p, Error [])
        | _, (Error _ as e) -> (p, e))
      pages
  in
  let errors = List.concat_map (fun (_, r) -> match r with Error ds -> ds | Ok _ -> []) configs in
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
let settings_of (loaded : Model.page_in list) =
  let t = Hashtbl.create 64 and found = ref [] in
  List.iter
    (fun (l : Model.page_in) ->
      let s, ds = Settings.of_config l.config in
      found := List.rev_append ds !found;
      Hashtbl.replace t (Discover.template l.page) s)
    loaded;
  ( (fun f -> Option.value ~default:Settings.none (Hashtbl.find_opt t f)),
    List.sort_uniq compare !found )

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
