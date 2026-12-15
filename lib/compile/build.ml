(* A compile in memory (section 6): config and model, every page rendered, the assemble stage, links,
   the schema, and the files that would ship. Nothing touches the output folder here. *)
open Lfm_base
open Lfm_site

type frame = { path : string; output : string; url : string; html : string; reads : string list }
(** A page as verified, with its output name and the base URL for painting. *)

type preview = {
  frames : frame list;
  files : Lfm_native.Style.file list;
  paths : string list;
  assets : Output.t list;
  downloads : Output.t list;
  packages : Output.t list;
  previews : Output.t list;
}
(** A live build's browser and paint inputs, including pages with errors. No documents. *)

type output = Output.t
type config = Settings.t

type deliverable = {
  kind : Lfm_deliver.Kind.t;
  name : string;
  page : string;
  editions : (string * int) list;
  folder : string option;
  public : string option;
  step : string option;
  stores : bool;
  owner : string list;
}

type scored = { path : string; intensity : Intensity.t; scores : Lfm_check.Lighthouse.scores }

type result = {
  pages : int;
  deliverables : deliverable list;
  outputs : output list;
  distribution : output list;
  previews : output list;
  findings : Diagnostic.t list;
  partial : bool;
  configs : (string * config) list;
  briefs : Brief.page list;
  verified : int;
  hinted : int;
  sized : int;
  critical : int;
  pages_seen : Lfm_check.Site.page list;
  scored : scored list;
  images : Media.stats;
}

let frame_dir path = if path = "/" then "index" else String.sub path 1 (String.length path - 1)

let output_dir : Discover.project -> string = function
  | Standalone p -> Filename.concat p.dir "output"
  | Site { root; _ } -> Filename.concat root "_output"

let distribution_dir : Discover.project -> string = function
  | Standalone p -> Filename.concat p.dir "distribution"
  | Site { root; _ } -> Filename.concat root "_distribution"

let preview_dir : Discover.project -> string = function
  | Standalone p -> Filename.concat p.dir ".lfm/preview"
  | Site { root; _ } -> Filename.concat root ".lfm/preview"

(* ── Components: each named as a template identifier, parsed, structured, its inputs inferred ── *)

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

(* public/ in each page and _public/ at a site's root, with the folder each ships to. *)
let public_folders : Discover.project -> (string * string) list = function
  | Standalone p -> [ (Filename.concat p.dir "public", "") ]
  | Site { root; pages; _ } ->
      (Filename.concat root "_public", "")
      :: List.map
           (fun (p : Discover.page) ->
             ( Filename.concat p.dir "public",
               if p.path = "/" then "" else String.sub p.path 1 (String.length p.path - 1) ^ "/" ))
           pages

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

(* Links against the page graph. Orphans are a whole-site question; a targeted run reports only
   its own pages' links. *)
let check_links ~par ~base_url ~slash ~declared ~in_scope ~whole_site ~free pages rendered
    link_pages =
  let template = Discover.template in
  let scope_files = Hashtbl.create 64 in
  List.iter
    (fun (p : Discover.page) -> if in_scope p then Hashtbl.replace scope_files (template p) ())
    pages;
  (* Pages that exist and did not render: a template error, or a config that did not load. Their
     own findings say why. *)
  let unread =
    let ok = Hashtbl.create 64 in
    List.iter
      (fun ((p : Discover.page), r) -> if Result.is_ok r then Hashtbl.replace ok p.path ())
      rendered;
    List.filter_map
      (fun (p : Discover.page) ->
        if Hashtbl.mem ok p.path then None else Some (Model.served ~base_url ~slash p.path))
      pages
  in
  Links.check ~par ?base:base_url ~slash ~declared ~unread ~free link_pages
  |> List.filter (fun (d : Diagnostic.t) ->
      match d.location with
      | Some l ->
          Hashtbl.mem scope_files l.file
          && (whole_site || d.rule <> Rule.id Compile_rules.links_orphan)
      | None -> true)

(* The schema: types and required keys, limits that only tighten, keys nothing reads. A value
   shared through lfm-root.json is reported once. *)
let schema_findings ~site ~root_cfg ~own ~read ~in_scope (loaded : Model.page_in list) =
  let seen = Hashtbl.create 64 in
  List.concat_map
    (fun (l : Model.page_in) ->
      if not (in_scope l.page) then []
      else
        Schema.validate ~site l.config
        @ (match (root_cfg, Hashtbl.find_opt own l.page.path) with
          | Some r, Some o -> Schema.tighten ~root:r ~own:o ~page:l.config
          | _ -> [])
        @ Schema.retired l.config @ Schema.unused ~read l.config)
    loaded
  |> List.filter (fun d ->
      let fresh = not (Hashtbl.mem seen d) in
      Hashtbl.replace seen d ();
      fresh)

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

(* Every file that ships besides the pages: [generated] (sitemap, robots, assets) and public/ and
   _public/ verbatim (a file there may replace a generated default; any other collision is an
   error). Pages are known by their paths here; their bytes come from verify. *)
let other_files project ~slash (pages : Discover.page list) generated =
  let paths = Hashtbl.create 64 in
  List.iter
    (fun (p : Discover.page) -> Hashtbl.replace paths (Model.output_file ~slash p.path) ())
    pages;
  let all, findings =
    Public.collect
      ~root:
        (match (project : Discover.project) with Standalone p -> p.dir | Site { root; _ } -> root)
      ~folders:(public_folders project)
      (List.map
         (fun path -> { Output.path; body = Bytes "" })
         (List.of_seq (Hashtbl.to_seq_keys paths))
      @ generated)
  in
  (List.filter (fun (o : Output.t) -> not (Hashtbl.mem paths o.path)) all, findings)

(* The page concept's look, which a printable holds to once the page has a concept. *)
let printable_look (briefs : Brief.page list) (p : Discover.page) id =
  List.find_map
    (fun (b : Brief.page) ->
      if b.dir = p.dir then
        Option.map
          (fun (c : Lfm_concept.Concept_check.summary) ->
            {
              Lfm_printable.Build.families = c.families;
              colors = c.colors;
              art =
                Option.map
                  (function
                    | Lfm_concept.Concept_check.Drawn -> Lfm_printable.Build.Drawn
                    | Owner -> Owner
                    | Licensed -> Licensed
                    | Generated -> Generated
                    | No_art -> No_art)
                  (List.assoc_opt id c.art);
            })
          b.concept
      else None)
    briefs

let schema_stage = Stage.create ()
let public = Stage.create ()
let model_stage = Stage.create ()
let serialization = Stage.create ()
let products_stage = Stage.create ()
let product_ids = Stage.create ()
let ambient today = Stage.ambient ~date:(Lfm_research.Day.to_string today) ~options:[]

let pipeline ?schedule ?preview ~par ~today (project : Discover.project) =
  let pages, comp_names, root, scope =
    match project with
    | Standalone p -> ([ p ], [], None, [ p.path ])
    | Site { pages; components; root; scope } -> (pages, components, Some root, scope)
  in
  let in_scope =
    let t = Hashtbl.create 64 in
    List.iter (fun s -> Hashtbl.replace t s ()) scope;
    fun (p : Discover.page) -> Hashtbl.mem t p.path
  in
  let whole_site = List.length scope = List.length pages in
  let components, comp_errs =
    match root with Some r -> Rendering.components r comp_names | None -> ([], [])
  in
  let comps = List.map Rendering.definition components in
  let root_cfg, root_errs =
    match Project.root_config project with Ok c -> (c, []) | Error ds -> (None, ds)
  in
  (* ── Config and the page model: every page's, in scope or not (site.pages and links need all) ── *)
  let cfg_errs, loaded, own =
    Prof.stage "configs" (fun () -> load_configs ~par ~root_errs ~root_cfg pages)
  in
  let model, site_shape, settings, settings_findings, config_dirs, declared =
    Prof.stage "model" (fun () ->
        Stage.get model_stage "" (root_cfg, loaded) @@ fun () ->
        let model = Model.build ~root:root_cfg loaded in
        let settings, findings = settings_of loaded in
        let config_dirs, declared = config_strings loaded in
        (model, Lfm_tmpl.Check.shape_of model.site, settings, findings, config_dirs, declared))
  in
  let template = Discover.template in
  let site_cfg = model.settings and slash = model.slash and base_url = model.base_url in
  (* ── The brief: the research and concept each page in scope stands on ── *)
  let brief_findings, briefs =
    Prof.stage "brief" (fun () ->
        Brief.check ~par ~today ~root
          (List.filter_map
             (fun (l : Model.page_in) ->
               if not (in_scope l.page) then None
               else
                 let s = settings (template l.page) in
                 Some (l.page, s.intensity, s.level, l.config))
             loaded))
  in
  (* ── Render: every page, in parallel; only the scope reports and ships ── *)
  let rendered =
    Prof.stage "render" (fun () ->
        if root_errs <> [] || model.findings <> [] then Rendering.none
        else
          Rendering.run ~par ~site:model.site ~site_shape ~comps:components
            ~whole:
              (List.length model.pages = List.length pages
              && List.for_all (fun ((p : Discover.page), _) -> in_scope p) model.pages)
            model.pages)
  in
  (* ── Deliverables: every kind a page sells, each made from the page's context ── *)
  let unsold = ref [] in
  let products =
    Prof.stage "deliverables" (fun () ->
        if root_errs <> [] || model.findings <> [] then []
        else
          let configs = Hashtbl.create 64 in
          List.iter (fun (l : Model.page_in) -> Hashtbl.replace configs l.page.path l.config) loaded;
          (* A download folder may not be a page, a group or a name lfm keeps ("_…"). *)
          let firsts = Hashtbl.create 64 in
          List.iter
            (fun ((q : Discover.page), _) ->
              match String.split_on_char '/' q.path with
              | _ :: first :: _ -> Hashtbl.replace firsts first ()
              | _ -> ())
            model.pages;
          let paths = List.map (fun ((p : Discover.page), _) -> p.path) model.pages in
          let taken path = String.starts_with ~prefix:"_" path || Hashtbl.mem firsts path in
          (* Every kind a page sells, made once; a page out of scope only when a bundle holds
             one of its deliverables. *)
          let made = Hashtbl.create 64 in
          let of_page ((p : Discover.page), value) =
            match Hashtbl.find_opt made p.path with
            | Some r -> r
            | None ->
                let ctx =
                  {
                    Lfm_deliver.Context.dir = p.dir;
                    path = p.path;
                    config = Hashtbl.find_opt configs p.path;
                    config_file = Filename.concat p.dir "lfm.json";
                    taken;
                    copy = Some (settings (template p)).copy;
                    today;
                    base = model.base_url;
                    served = Model.served ~base_url:model.base_url ~slash:model.slash p.path;
                  }
                in
                let make ~id (kind : Lfm_deliver.Kind.t) =
                  match kind with
                  | Printable ->
                      Lfm_printable.Sell.product ~par ~id ~site:model.site ~site_shape
                        ~components:comps ~page:value
                        ~title:
                          (Option.value ~default:"" (Lfm_deliver.Context.string ctx [ "title" ]))
                        ~look:(printable_look briefs p id) ctx
                  | Spreadsheet -> Lfm_spreadsheet.Deliverable.product ~par ~id ctx
                  | Document -> Lfm_document.Deliverable.product ~par ~id ctx
                  | Deck -> Lfm_deck.Deliverable.product ~par ~id ctx
                  | Paper -> Lfm_paper.Deliverable.product ~par ~id ctx
                  | Book -> Lfm_book.Book.product ~par ~id ctx
                  | Bundle -> None
                in
                (* Every product of the page by its folder: several of a kind side by side. *)
                let r =
                  ( ctx,
                    List.filter_map
                      (fun (id, kind) ->
                        let folder = Lfm_deliver.Context.folder ctx id in
                        let printable =
                          if kind = Lfm_deliver.Kind.Printable then
                            Some (model.site, comps, printable_look briefs p id)
                          else None
                        in
                        Stage.get_with_files products_stage folder
                          (ctx.config, p.path, paths, ctx.base, ctx.served, printable)
                        @@ fun () ->
                        (* Native layouts can open fonts and images directly. *)
                        Stage.sources folder;
                        if kind = Lfm_deliver.Kind.Printable then
                          List.iter
                            (fun (c : Lfm_tmpl.Component.t) ->
                              Stage.sources (Filename.dirname c.file))
                            comps;
                        Prof.tally
                          ("deliverable " ^ Lfm_deliver.Kind.name kind)
                          (fun () -> make ~id kind))
                      (Stage.get product_ids p.dir ctx.config (fun () ->
                           Lfm_deliver.Context.ids ctx)) )
                in
                Hashtbl.replace made p.path r;
                r
          in
          let find path id =
            List.find_map
              (fun (((q : Discover.page), _) as page) ->
                if q.path <> path then None
                else
                  List.find_opt (fun (t : Lfm_deliver.Product.t) -> t.id = id) (snd (of_page page)))
              model.pages
          in
          List.concat_map
            (fun (((p : Discover.page), _) as page) ->
              if not (in_scope p) then []
              else
                let ctx, own = of_page page in
                let bundles, loose = Products.all ~paths ~own ~find ctx in
                unsold := loose @ !unsold;
                own @ bundles)
            model.pages)
  in
  (* A component a deliverable's template calls is used, as one a page calls is. *)
  let rendered =
    let calls = List.map (fun (t : Lfm_deliver.Product.t) -> t.calls) products in
    if List.mem None calls then { rendered with Rendering.unused = [] }
    else
      let files =
        List.filter_map
          (fun n ->
            List.find_map
              (fun (c : Lfm_tmpl.Component.t) -> if c.name = n then Some c.file else None)
              comps)
          (List.concat_map Option.get calls)
      in
      {
        rendered with
        unused =
          List.filter
            (fun (d : Diagnostic.t) ->
              match d.location with Some l -> not (List.mem l.file files) | None -> true)
            rendered.unused;
      }
  in
  let read_fields = Hashtbl.create 128 in
  let note f = Hashtbl.replace read_fields f () in
  List.iter note rendered.fields;
  let render_warnings =
    rendered.unused
    @ List.concat_map
        (fun (r : Rendering.page) -> if in_scope r.page then r.warnings else [])
        rendered.pages
  in
  let remaining =
    List.fold_left
      (fun n (r : Rendering.page) -> if Result.is_ok r.result then n + 1 else n)
      0 rendered.pages
  in
  Option.iter
    (fun plan ->
      Schedule.pending plan
        (List.filter_map
           (fun (r : Rendering.page) -> if Result.is_ok r.result then Some r.page.path else None)
           rendered.pages))
    schedule;
  List.iter
    (fun (r : Rendering.page) ->
      match r.result with Error ds -> Stage.early ds remaining | Ok _ -> ())
    rendered.pages;
  (* ── Assemble: CSS, JS and every referenced file ── *)
  let assets =
    Prof.stage "assets" (fun () ->
        Assets.assemble ~par ~mode:(Bundling.of_config site_cfg) ~root ~outdir:(output_dir project)
          ~base:base_url ~site:model.site ~site_shape ~read:note
          (List.filter_map
             (fun (r : Rendering.page) ->
               match r.result with
               | Ok (html, used) ->
                   Some
                     {
                       Assets.page = r.page;
                       config_dirs = config_dirs r.page.path;
                       html;
                       value = r.value;
                       used;
                     }
               | Error _ -> None)
             rendered.pages))
  in
  let assembled = Hashtbl.create 64 in
  List.iter (fun (path, html) -> Hashtbl.replace assembled path html) assets.pages;
  let rendered =
    List.map
      (fun (r : Rendering.page) ->
        ( r.page,
          Result.map
            (fun _ -> Option.value ~default:[] (Hashtbl.find_opt assembled r.page.path))
            r.result ))
      rendered.pages
  in
  (* ── Links against the page graph ── *)
  let link_pages =
    List.filter_map
      (fun ((p : Discover.page), r) ->
        Result.to_option
          (Result.map
             (fun html ->
               { Links.path = Model.served ~base_url ~slash p.path; file = template p; html })
             r))
      rendered
    (* A freebie's page is a page of the site: linked, in the sitemap, an orphan until a page
       links to it. Its findings point at the page that gives it away. *)
    @ List.filter_map
        (fun (t : Lfm_deliver.Product.t) ->
          Option.bind t.public (fun (pub : Lfm_deliver.Product.public) ->
              List.find_map
                (fun (p : Discover.page) ->
                  if p.path = t.page then
                    Some { Links.path = pub.address; file = template p; html = pub.html }
                  else None)
                pages))
        products
  in
  let link_findings =
    Prof.stage "links" (fun () ->
        check_links ~par ~base_url ~slash ~declared ~in_scope ~whole_site
          ~free:(fun path ->
            List.exists
              (fun (t : Lfm_deliver.Product.t) ->
                match t.public with Some p -> p.address = path | None -> false)
              products)
          pages rendered link_pages)
  in
  let generated =
    List.filter_map
      (fun (path, body) -> Option.map (fun s -> { Output.path; body = Bytes s }) body)
      [
        ("sitemap.xml", Links.sitemap ~base:base_url link_pages);
        ("robots.txt", Links.robots ~base:base_url);
      ]
  in
  (* ── The schema: types and required keys, limits that only tighten, keys nothing reads ── *)
  let schema =
    Prof.stage "schema" (fun () ->
        let fields = List.of_seq (Hashtbl.to_seq_keys read_fields) in
        Stage.get schema_stage "" (scope, root_cfg, own, loaded, fields) @@ fun () ->
        schema_findings ~site:(root <> None) ~root_cfg ~own ~read:(Hashtbl.mem read_fields)
          ~in_scope loaded)
  in
  let empty =
    match project with
    | Site { root; scope = []; _ } ->
        [
          Rule.at Compile_rules.site_empty root "There are no pages under this folder."
            ~fix:"Create one with lfm init <name> inside the site.";
        ]
    | _ -> []
  in
  (* ── What would ship ── *)
  let shipped =
    Prof.stage "serialise" (fun () ->
        List.filter_map
          (fun ((p : Discover.page), r) ->
            match r with Ok html when in_scope p -> Some (p, html) | _ -> None)
          rendered
        |> Lfm_par.map par (fun ((p : Discover.page), html) ->
            (* Comments never ship; the rules check the tree as it ships. *)
            let tree, bytes =
              Stage.get serialization p.dir html (fun () ->
                  let tree = Lfm_html.Html.without_comments html in
                  (tree, Lfm_html.Html.compact tree))
            in
            (p, tree, bytes)))
  in
  let concepts = concepts_of briefs in
  let urls = urls_of model.pages in
  (* What each output page's config sets, for lfm check of this site's output. *)
  let configs =
    List.map
      (fun (l : Model.page_in) ->
        (Model.output_file ~slash l.page.path, settings (template l.page)))
      loaded
  in
  (* ── Every file that ships besides the pages ── *)
  let files, public_findings =
    let pages = List.map (fun ((p : Discover.page), _, _) -> p) shipped in
    Stage.get public "" (project, slash, pages, generated, assets.files) @@ fun () ->
    other_files project ~slash pages (generated @ assets.files)
  in
  (* ── Verify: each page as a browser reads it, styled, and checked at its config's levels ── *)
  let served =
    Prof.stage "served" @@ fun () ->
    Served.make ~par ~base_url ~known:assets.shipped ~made:assets.made ~previews:assets.previews
      files
  in
  let page_url =
    (* At the site's origin, or the stand-in's, as the files it loads are. *)
    let origin = match base_url with Some b -> Url.origin b | None -> Served.base served in
    let t = Hashtbl.create 64 in
    List.iter
      (fun ((p : Discover.page), _) ->
        Hashtbl.replace t (template p) (origin ^ Model.served ~base_url ~slash p.path))
      model.pages;
    Hashtbl.find_opt t
  in
  let verified, fresh, engine =
    Verified.pages ?schedule ~par
      ~prior:
        [
          root_errs;
          comp_errs;
          cfg_errs;
          model.findings;
          schema;
          link_findings;
          assets.findings;
          public_findings;
          brief_findings;
        ]
      ~interact:(fun f -> Intensity.compare (settings f).intensity Balanced >= 0)
      ~served
      ~page:(fun (r : Oracle.read) styles ~asset ~shipped ~made ->
        let f = r.page.file in
        let s = settings f in
        Lfm_check.Page.v ?at:r.at ~level:s.level ?url:(urls f) ~budget:s.budget ~offers:s.offers
          ~intensity:s.intensity ~copy:s.copy ?concept:(concepts f) ?styles ~asset ~shipped ~made
          ~file:f ~bytes:r.page.bytes r.browser)
      (List.map
         (fun ((p : Discover.page), tree, bytes) ->
           let f = template p in
           {
             Verified.file = f;
             path = p.path;
             url = page_url f;
             tree;
             bytes;
             inputs = ((settings f).text, concepts f);
           })
         shipped)
  in
  let shipped =
    List.map2
      (fun ((p : Discover.page), tree, _) (_, (v : Verified.t)) -> (p, tree, v.bytes))
      shipped verified
  in
  let each f = List.concat_map (fun (_, v) -> f v) verified in
  let repairs = each (fun (v : Verified.t) -> v.repairs)
  and compaction = each (fun v -> v.compaction) in
  let checked =
    settings_findings
    @ each (fun v -> v.findings)
    @ Prof.stage "site rules" (fun () ->
        Lfm_check.Catalogue.site (List.map (fun (_, (v : Verified.t)) -> v.summary) verified))
  in
  let style_errors = engine @ each (fun v -> v.style_error) in
  let downloads =
    List.concat_map
      (fun (t : Lfm_deliver.Product.t) ->
        List.map (fun (path, b) -> { Output.path; body = Bytes b }) t.output)
      products
  in
  let outputs =
    List.map
      (fun ((p : Discover.page), _, bytes) ->
        { Output.path = Model.output_file ~slash p.path; body = Bytes bytes })
      shipped
    @ files @ downloads
  in
  (* deliver.leak: a download folder named by any page. *)
  let leaks =
    Lfm_deliver.Product.leaks products
      (List.map (fun ((p : Discover.page), _, bytes) -> (template p, bytes)) shipped)
  in
  let files_of f =
    List.concat_map
      (fun (t : Lfm_deliver.Product.t) ->
        List.map (fun (path, b) -> { Output.path; body = Bytes b }) (f t))
      products
  in
  let distribution = files_of (fun t -> t.distribution) in
  let previews = files_of (fun t -> t.previews) in
  Option.iter
    (fun send ->
      let frames =
        List.map2
          (fun ((p : Discover.page), _, html) (_, (v : Verified.t)) ->
            {
              path = p.path;
              output = Model.output_file ~slash p.path;
              url = Option.get (page_url (template p));
              html;
              reads = v.reads;
            })
          shipped verified
      in
      send
        {
          frames;
          files = Served.styles served;
          paths = Served.paths served;
          assets = files;
          downloads;
          packages = distribution;
          previews;
        })
    preview;
  (* ── commerce.secrets: in every config value and every text file that ships ── *)
  let secrets =
    Prof.stage "secrets" (fun () ->
        let templates = Hashtbl.create 64 in
        List.iter
          (fun ((p : Discover.page), _, _) ->
            Hashtbl.replace templates (Model.output_file ~slash p.path) (template p))
          shipped;
        Secrets.scan ~par
          ~configs:(List.map (fun (l : Model.page_in) -> l.config) loaded)
          ~template:(Hashtbl.find_opt templates) ~body:(Served.body served) outputs)
  in
  {
    pages = List.length scope;
    deliverables =
      List.map
        (fun (t : Lfm_deliver.Product.t) ->
          {
            kind = t.kind;
            name = t.name;
            page = t.page;
            editions = t.editions;
            folder =
              Lfm_deliver.Product.folder ~output:(output_dir project)
                ~distribution:(distribution_dir project) t;
            public = Option.map (fun (p : Lfm_deliver.Product.public) -> p.address) t.public;
            step = t.step;
            stores = t.stores;
            owner = t.owner;
          })
        products;
    outputs;
    distribution;
    previews;
    findings =
      List.concat
        [
          empty;
          root_errs;
          comp_errs;
          cfg_errs;
          model.findings;
          schema;
          List.concat_map
            (fun ((p : Discover.page), r) ->
              match r with Error ds when in_scope p -> ds | _ -> [])
            rendered;
          render_warnings;
          List.concat_map (fun (t : Lfm_deliver.Product.t) -> t.findings) products;
          !unsold;
          Lfm_deliver.Product.collisions products;
          link_findings;
          repairs;
          compaction;
          checked;
          style_errors;
          secrets;
          leaks;
          assets.findings;
          public_findings;
          Prof.stage "formatting" (fun () -> Fmt.unformatted ~par project);
          brief_findings;
        ];
    briefs;
    partial = not whole_site;
    configs;
    verified = fresh;
    images = assets.images;
    hinted = List.fold_left (fun n (_, (v : Verified.t)) -> n + v.hinted) 0 verified;
    sized = List.fold_left (fun n (_, (v : Verified.t)) -> n + v.sized) 0 verified;
    critical = List.length (List.filter (fun (_, (v : Verified.t)) -> v.critical) verified);
    pages_seen = List.map (fun (_, (v : Verified.t)) -> Lfm_check.Site.page v.summary) verified;
    scored =
      List.map2
        (fun ((p : Discover.page), _, _) (_, (v : Verified.t)) ->
          {
            path = p.path;
            intensity = (settings (template p)).intensity;
            scores = (Lfm_check.Site.page v.summary).scores;
          })
        shipped verified;
  }

let compile ?schedule ?preview ?(par = Lfm_par.sequential) ?(today = Lfm_research.Day.today ())
    (project : Discover.project) =
  (* One day for the whole compile: research dates and every page's key agree on it. *)
  let scope = match project with Standalone p -> p.dir | Site { root; _ } -> root in
  Stage.run ~scope ~ambient:(ambient today) @@ fun () ->
  pipeline ?schedule ?preview ~par ~today project

(* ── The result never depends on scheduling ── *)

let%test
    "a compile on every core equals a compile on one, findings included [budget 800ms: two \
     compiles with esbuild]" =
  Lfm_testkit.with_temp_dir "lfm-par" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json" {|{"url":"https://par.test","language":"en","description":"A test page."}|};
  write "_shared/card/card.html"
    {|<article class="card"><a href="{{ href }}">{{ title }}</a>{{ caller() }}<img src="dot.svg" alt=""></article>|};
  write "_shared/card/card.css" ".card{padding:1rem}";
  write "_shared/card/card.js" "document.body.dataset.cards = '1';";
  write "_shared/card/dot.svg"
    {|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2 2"><circle cx="1" cy="1" r="1"/></svg>|};
  write "_shared/nav/nav.html"
    {|<nav>{% for n in site.pages %}<a href="{{ n.path }}">{{ n.title }}</a>{% endfor %}</nav>|};
  for i = 1 to 24 do
    let d = Printf.sprintf "p%02d/" i in
    write (d ^ "lfm.json") (Printf.sprintf {|{"title":"Page %d"}|} i);
    write (d ^ "page.css") (Printf.sprintf "h1{color:#%06x}" (i * 4099));
    write (d ^ "page.js") (Printf.sprintf "console.log(%d);" i);
    write (d ^ "page.html")
      (if i = 7 then
         "<!doctype html><html><head><title>x</title></head><body>{{ page.nope }}</body></html>"
       else
         {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body>{{ nav() }}{% call card(title=page.title, href=page.path) %}<p>{{ page.description }}</p>{% endcall %}</body></html>|})
  done;
  let run par =
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p ->
        let r = compile ~par p in
        ( List.map
            (fun (o : Output.t) ->
              ( o.path,
                match o.body with
                | Bytes b -> b
                | Link f | Copy f -> "file:" ^ Filename.basename f.src ))
            r.outputs,
          r.findings )
    | Error _ -> ([], [])
  in
  let one = run Lfm_par.sequential in
  (* A real pool, whatever the machine's core count. *)
  let all = Lfm_par.run ~domains:4 run in
  fst one <> [] && snd one <> [] && one = all

let%test "a page whose lfm.json does not load is still a page: no false links or unused parts" =
  Lfm_testkit.with_temp_dir "lfm-page-err" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json" {|{"url":"https://x.test","language":"en","description":"A test page."}|};
  write "_shared/badge/badge.html" "<b>badge</b>";
  write "a/lfm.json" {|{"title":"A"}|};
  write "a/page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><title>{{ page.title }}</title></head><body><a href="/b/">B</a></body></html>|};
  write "b/lfm.json" {|{"title": }|};
  write "b/page.html" "<!doctype html><html><body>{{ badge() }}</body></html>";
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let rules =
        List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) (compile p).findings
      in
      List.mem "config.invalid" rules
      && (not (List.mem "links.unknown" rules))
      && not (List.mem "template.unused" rules)
  | Error _ -> false

let%test "a broken lfm-root.json is reported once, not once per page" =
  Lfm_testkit.with_temp_dir "lfm-root-err" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json" {|{"url": }|};
  List.iter
    (fun d ->
      write (d ^ "/lfm.json") {|{"title":"T"}|};
      write (d ^ "/page.html") "<!doctype html><html><head><title>t</title></head></html>")
    [ "a"; "b"; "c" ];
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      List.length
        (List.filter
           (fun (d : Lfm_base.Diagnostic.t) ->
             match d.location with
             | Some l -> Filename.basename l.file = "lfm-root.json"
             | None -> false)
           r.findings)
      = 1
      && r.outputs = []
  | Error _ -> false

let%test
    "a project under a non-ASCII folder bundles its JS [budget 400ms: one compile with esbuild]" =
  Lfm_testkit.with_temp_dir "lfm-b\xc3\xa4ckerei" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm.json"
    {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev"}|};
  write "page.js" "document.body.dataset.ok = '1';";
  write "page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>x</p></main></body></html>|};
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      (not
         (List.exists
            (fun (d : Lfm_base.Diagnostic.t) -> d.severity = Lfm_base.Severity.Error)
            r.findings))
      && List.exists
           (fun (o : Output.t) ->
             match o.body with
             | Bytes b -> o.path = "index.html" && Lfm_base.Text.contains b "dataset.ok"
             | Link _ | Copy _ -> false)
           r.outputs
  | Error _ -> false

let%test
    "copy config reaches every page; a bad entry is one finding at its key [budget 400ms: a \
     compile]" =
  Lfm_testkit.with_temp_dir "lfm-copy" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json"
    {|{"url":"https://copy.test","language":"en","description":"A test page.",
       "copyBans":[{"phrase":"hidden gem","severity":"error","hint":"Name the place."},{"phrase":"x","severity":"fatal"}],
       "copyRequires":[{"snippet":"beacon.js","scope":"html","before":"</body>","exactly":1,"severity":"error"}]}|};
  let page body =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1>|}
    ^ body ^ {|</main></body></html>|}
  in
  let beacon = {|<script src="https://stats.copy.test/beacon.js" defer></script>|} in
  write "a/lfm.json" {|{"title":"Alpha"}|};
  write "a/page.html" (page ("<p>A hidden gem by the sea.</p>" ^ beacon));
  write "b/lfm.json" {|{"title":"Beta"}|};
  write "b/page.html" (page "<p>No beacon here.</p>");
  write "c/lfm.json" {|{"title":"Gamma","copyBans":[{"phrase":"sea","severity":"warning"}]}|};
  write "c/page.html" (page ("<p>By the sea.</p>" ^ beacon));
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      let found rule file =
        List.filter
          (fun (d : Diagnostic.t) ->
            Rule_id.to_string d.rule = rule
            && match d.location with Some l -> Text.contains l.file file | None -> false)
          r.findings
      in
      List.length (found "copy.banned" "a/") = 1
      && found "copy.banned" "b/" = []
      && List.length (found "copy.required" "b/") = 1
      && found "copy.required" "a/" = []
      && List.length (found "copy.config" "lfm-root.json") = 1
      && List.length (found "config.loosened" "c/lfm.json") = 1
      && List.length (found "copy.avoided" "c/") = 1
  | Error _ -> false

let%test "a shared component's copy repeats freely; a page's own does not [budget 400ms: a compile]"
    =
  Lfm_testkit.with_temp_dir "lfm-cross" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json"
    {|{"url":"https://cross.test","language":"en","description":"A test page."}|};
  write "_shared/promise/promise.html"
    "<aside><p>Every order ships within two working days from our bakery in Kiel.</p></aside>";
  List.iter
    (fun d ->
      write (d ^ "/lfm.json") (Printf.sprintf {|{"title":"%s"}|} d);
      write (d ^ "/page.html")
        {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1><p>We bake every loaf by hand in our small shop in Kiel.</p>{{ promise() }}</main></body></html>|})
    [ "a"; "b" ];
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let cross =
        List.filter
          (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "copy.cross-page")
          (compile p).findings
      in
      List.length cross = 1
      && List.for_all (fun (d : Diagnostic.t) -> Text.contains d.message "We bake") cross
  | Error _ -> false

let%test "template.unused and template.empty in a whole-site compile [budget 400ms: a compile]" =
  Lfm_testkit.with_temp_dir "lfm-tmpl" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json" {|{"url":"https://t.test","language":"en","description":"A test page."}|};
  write "_shared/card/card.html" "<article>{{ title }}</article>";
  write "_shared/badge/badge.html" "<span>{{ label }}</span>";
  write "a/lfm.json" {|{"title":"Alpha","note":"","items":[]}|};
  write "a/page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1><p>{{ page.note }}</p><ul>{% for i in page.items %}<li>{{ i }}</li>{% endfor %}</ul>{% if false %}{{ card(title="x") }}{% endif %}</main></body></html>|};
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let found rule =
        List.filter (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = rule) (compile p).findings
      in
      let unused = found "template.unused" in
      List.length unused = 1
      && List.for_all (fun (d : Diagnostic.t) -> Text.contains d.message "badge") unused
      && List.length (found "template.empty") = 2
  | Error _ -> false

(* Config as lfm fmt writes it, so a clean page has no findings at all. *)
let%fixture canonical rel s =
  if Filename.check_suffix rel ".json" then
    match Json_src.canonical ~file:rel s with Ok c -> c | Error _ -> s
  else s

let%fixture compile_page ~files =
  Lfm_testkit.with_temp_dir "lfm-js" @@ fun root ->
  List.iter (fun (rel, s) -> Fs.write_atomic (Filename.concat root rel) (canonical rel s)) files;
  match Lfm_site.Discover.discover Project.fs root with Ok p -> Some (compile p) | Error _ -> None

let%test "a lazily imported script ships with the page [budget 400ms: one compile with esbuild]" =
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
          );
          ("page.js", "import('./lazy.js').then((m) => m.run());");
          ("lazy.js", "export function run() { document.body.dataset.lazyRan = '1'; }");
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>x</p></main></body></html>|}
          );
        ]
  with
  | Some r ->
      List.exists
        (fun (o : Output.t) ->
          match o.body with
          | Bytes b -> Filename.check_suffix o.path ".js" && Lfm_base.Text.contains b "lazyRan"
          | Link _ | Copy _ -> false)
        r.outputs
  | None -> false

let%test "CSS imported from JS is an error at the import [budget 400ms: one compile with esbuild]" =
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev"}|} );
          ("page.js", "import './x.css';");
          ("x.css", "p{color:red}");
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>x</p></main></body></html>|}
          );
        ]
  with
  | Some r ->
      List.exists
        (fun (d : Lfm_base.Diagnostic.t) ->
          Lfm_base.Text.contains d.message "CSS cannot be imported from JavaScript")
        r.findings
  | None -> false

let%test
    "pages whose slugs coincide (/a-b, /a/b) keep their own script, and share a stylesheet only \
     when it is the same; under a base path every link checks [budget 400ms: one compile with \
     esbuild]" =
  (* esbuild's entry hash covers the entry's path, so equal code under one name stays two files;
     equal CSS under one name is one file both pages load. *)
  Lfm_testkit.with_temp_dir "lfm-slugs" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) (canonical rel s) in
  write "lfm-root.json"
    {|{"url":"https://x.dev/docs/","language":"en","description":"A test page.","assets":"efficient","socialImage":{"src":"_shared/share.svg","alt":"A card."}}|};
  write "_shared/share.svg"
    {|<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630"><rect width="1200" height="630" fill="#123"/></svg>|};
  write "_shared/w/w.html" "<i>w</i>";
  write "_shared/w/w.js" "document.body.dataset.w = '1';";
  let page =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"><meta property="og:type" content="website"><meta property="og:url" content="{{ page.url }}"><meta property="og:title" content="{{ page.title }}"><meta property="og:image" content="{{ page.socialImage.src }}"></head><body><main><h1>{{ page.title }}</h1>{% for n in site.pages %}<a href="{{ n.path }}">{{ n.title }}</a>{% endfor %}{{ w() }}</main></body></html>|}
  in
  List.iter
    (fun (d, t) ->
      write (d ^ "/lfm.json") (Printf.sprintf {|{"title":"%s","description":"About %s."}|} t t);
      write (d ^ "/page.css") "i{color:red}";
      write (d ^ "/page.html") page)
    [ ("index", "Home"); ("a-b", "AB"); ("a/b", "A B") ];
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      let html path =
        List.find_map
          (fun (o : Output.t) ->
            match o.body with Bytes b when o.path = path -> Some b | _ -> None)
          r.outputs
      in
      let scripted path =
        match html path with
        | Some b ->
            Lfm_base.Text.contains b "<script"
            && Lfm_base.Text.contains b {|href=/docs/a/b/|}
            && Lfm_base.Text.contains b {|href=/docs/a-b/|}
        | None -> false
      in
      let paths = List.map (fun (o : Output.t) -> o.path) r.outputs in
      let script path =
        Option.bind (html path) (fun b ->
            Option.map
              (fun i ->
                match String.index_from_opt b i '>' with
                | Some j -> String.sub b i (j - i)
                | None -> "")
              (Lfm_base.Text.find b {|<script type=module src=|}))
      in
      r.findings = []
      && List.length (List.sort_uniq compare paths) = List.length paths
      && scripted "a-b/index.html" && scripted "a/b/index.html"
      && script "a-b/index.html" <> script "a/b/index.html"
  | Error _ -> false

let%test "page.jsx is a script entry [budget 400ms: one compile with esbuild]" =
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","socialImage":{"src":"share.svg","alt":"A card."}}|}
          );
          ( "share.svg",
            {|<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630"><rect width="1200" height="630" fill="#123"/></svg>|}
          );
          ("page.jsx", "/** @jsx h */\nconst h = (t) => t;\ndocument.body.dataset.jsx = <b />;");
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"><meta property="og:type" content="website"><meta property="og:url" content="{{ page.url }}"><meta property="og:title" content="{{ page.title }}"><meta property="og:image" content="{{ page.socialImage.src }}"></head><body><main><h1>T</h1><p>x</p><button type="button">Show the price</button></main></body></html>|}
          );
        ]
  with
  | Some r ->
      r.findings = []
      && List.exists
           (fun (o : Output.t) ->
             match o.body with
             | Bytes b -> Lfm_base.Text.contains b "dataset.jsx"
             | Link _ | Copy _ -> false)
           r.outputs
  | None -> false

let%test
    "checks run on the browser's tree and point at the author's line, in pages and components; \
     config levels apply [budget 400ms: one compile]" =
  Lfm_testkit.with_temp_dir "lfm-checks" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json"
    {|{"url":"https://x.dev/","language":"en","description":"A test page.","title":"T"}|};
  write "_shared/w/w.html" "<b>w</b>\n<li>stray</li>";
  (* No <head> or <body>: the browser implies them, and the checks see them. *)
  write "index/lfm.json" "{}";
  write "index/page.html"
    "<!doctype html><meta charset=\"utf-8\"><title>T</title>\n<p id=a>a</p>\n<p id=a>b</p>{{ w() }}";
  write "off/lfm.json" {|{"rules":{"html.ids":"off","html.content-model":"warn"}}|};
  write "off/page.html"
    "<!doctype html><meta charset=\"utf-8\"><title>T</title>\n<p id=a>a</p>\n<p id=a>b</p>{{ w() }}";
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      let at (d : Diagnostic.t) =
        match d.location with
        | Some { file; at = Some { line; _ } } ->
            Printf.sprintf "%s %s:%d %s" (Rule_id.to_string d.rule)
              (Filename.concat (Filename.basename (Filename.dirname file)) (Filename.basename file))
              line (Severity.to_string d.severity)
        | _ -> "elsewhere"
      in
      let html (d : Diagnostic.t) = String.starts_with ~prefix:"html." (Rule_id.to_string d.rule) in
      List.sort compare (List.map at (List.filter html r.findings))
      = [
          "html.content-model w/w.html:2 error";
          "html.content-model w/w.html:2 warn";
          "html.ids index/page.html:3 error";
        ]
  | Error _ -> false

let%test
    "a secret key is found in config, pages and shipped scripts, located and never printed [budget \
     400ms: one compile with esbuild]" =
  let key = "sk_live_" ^ String.make 24 'Q' in
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            Printf.sprintf
              {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient","stripe":"%s"}|}
              key );
          ("page.js", Printf.sprintf "\n\nconsole.log(%S);" key);
          ( "page.html",
            Printf.sprintf
              {|<!doctype html><html lang="en"><head><meta charset="utf-8"><title>T</title></head><body><p>%s {{ page.stripe }}</p></body></html>|}
              key );
        ]
  with
  | Some r ->
      let secrets =
        List.filter
          (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "commerce.secrets")
          r.findings
      in
      let where (d : Diagnostic.t) =
        let line = function
          | Some ({ line; _ } : Diagnostic.position) -> ":" ^ string_of_int line
          | None -> ""
        in
        match d.location with Some { file; at } -> Filename.extension file ^ line at | None -> "-"
      in
      List.sort compare (List.map where secrets) = [ ".html"; ".js:1"; ".json:7" ]
      && not
           (List.exists
              (fun (d : Diagnostic.t) -> Text.contains (d.message ^ d.fix) key)
              r.findings)
  | None -> false

let%test
    "a resource hint follows its file to where it ships, or goes with a warning [budget 400ms: a \
     compile with esbuild]" =
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev"}|} );
          ("page.css", "p{color:#123}");
          ("guide.pdf", "%PDF-1.4");
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"><link rel="preload" href="page.css" as="style"><link rel="prefetch" href="guide.pdf"><link rel="preload" href="https://cdn.example.com/x.css" as="style"></head><body><main><h1>T</h1><p>x <a href="guide.pdf">Guide</a></p></main></body></html>|}
          );
        ]
  with
  | Some r ->
      let page =
        List.find_map
          (fun (o : Output.t) ->
            match o.body with Bytes b when o.path = "index.html" -> Some b | _ -> None)
          r.outputs
        |> Option.value ~default:""
      in
      let hints =
        List.filter (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "assets.hint") r.findings
      in
      List.length hints = 1
      && Lfm_base.Text.contains (List.hd hints).message "\"page.css\""
      && (not (Lfm_base.Text.contains page "href=page.css"))
      && Lfm_base.Text.contains page "rel=prefetch href=/_assets/guide-"
      && Lfm_base.Text.contains page "https://cdn.example.com/x.css"
  | None -> false

(* ── Compiles again in one process (lfm dev, the agent service) ── *)

let%test
    "a compile again answers from memory, equal to a fresh one; what a page read is verified again \
     when it changes [budget 1500ms: seven compiles]" =
  Lfm_testkit.with_temp_dir "lfm-again" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json"
    {|{"url":"https://again.test","language":"en","description":"A test page."}|};
  write "_public/site.css" "p{color:#123456}";
  write "_public/app.js" "document.body.dataset.ready = '1';";
  let page head =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}">|}
    ^ head ^ {|</head><body><main><h1>{{ page.title }}</h1><p>Text.</p></main></body></html>|}
  in
  List.iter
    (fun d ->
      write (d ^ "/lfm.json") (Printf.sprintf {|{"title":"Page %s"}|} d);
      write (d ^ "/page.html")
        (page
           (match d with
           | "a" -> {|<link rel="stylesheet" href="/site.css">|}
           | "c" -> {|<script type="module" src="/app.js"></script>|}
           | _ -> "")))
    [ "a"; "b"; "c" ];
  let compile () =
    match Discover.discover Project.fs root with Ok p -> compile p | Error _ -> failwith "no site"
  in
  let same (x : result) (y : result) = x.findings = y.findings && x.outputs = y.outputs in
  let forget () = Stage.forget root in
  let first = compile () in
  let again = compile () in
  write "b/page.html" (page {|<meta name="robots" content="noindex">|});
  let edited = compile () in
  forget ();
  let edited_fresh = compile () in
  write "_public/site.css" "p{color:#654321}";
  let loaded = compile () in
  let loaded_again = compile () in
  write "_public/app.js" "document.body.dataset.ready = '2';";
  let script = compile () in
  write "c/lfm.json" {|{"title":"Page C, renamed"}|};
  let config = compile () in
  first.verified = 3 && again.verified = 0 && same first again && edited.verified = 1
  && edited_fresh.verified = 3 && same edited edited_fresh
  (* A stylesheet not named by its content may be loaded by any page or stylesheet: all again. *)
  && loaded.verified = 3
  && loaded_again.verified = 0
  (* A script is read by the checks, recorded, and compared again: only the page that loads it. *)
  && script.verified = 1
  && config.verified = 1

let%test
    "images get loading hints from where they render, and the report counts them [budget 400ms: \
     one compile]" =
  let svg =
    {|<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630"><rect width="1200" height="630" fill="#123"/></svg>|}
  in
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
          );
          ("hero.svg", svg);
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title></head><body style="margin:0"><main><h1>T</h1><img src="hero.svg" alt="The hero" width="1200" height="630" style="width:100%;height:auto"><div style="height:3000px"></div><img src="hero.svg" alt="Further down" width="600" height="315"></main></body></html>|}
          );
        ]
  with
  | Some r ->
      r.hinted = 2
      && List.exists
           (fun (o : Output.t) ->
             match o.body with
             | Bytes b ->
                 Lfm_base.Text.contains b
                   {|alt="The hero" width=1200 height=630 style=width:100%;height:auto fetchpriority=high|}
                 && Lfm_base.Text.contains b
                      {|alt="Further down" width=600 height=315 loading=lazy|}
             | Link _ | Copy _ -> false)
           r.outputs
  | None -> false

let%test
    "an unsized image gets its file's size, the report counts it, and a fresh compile ships the \
     same bytes [budget 600ms: two compiles]" =
  Lfm_testkit.with_temp_dir "lfm-sized" @@ fun root ->
  let png =
    Option.get
      (Base64.decode
         "iVBORw0KGgoAAAANSUhEUgAAAEAAAAAwCAIAAAAuKetIAAAAaElEQVR4nNXOQREAIAzAsFJJaEIsshCxB9coyLpnUyZxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEufvwNQDZ/IBvpuR8cQAAAAASUVORK5CYII=")
  in
  List.iter
    (fun (rel, s) -> Fs.write_atomic (Filename.concat root rel) (canonical rel s))
    [
      ( "lfm.json",
        {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
      );
      ("a.png", png);
      ( "page.html",
        {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title></head><body><main><h1>T</h1><img src="a.png" alt="Unsized"><img src="a.png" alt="Half" width="64"></main></body></html>|}
      );
    ];
  let run () =
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p -> Some (compile p)
    | Error _ -> None
  in
  let pages (r : result) =
    List.filter_map
      (fun (o : Output.t) ->
        match o.body with Bytes b -> Some (o.path, b) | Link _ | Copy _ -> None)
      r.outputs
  in
  match run () with
  | None -> false
  | Some first -> (
      Stage.forget root;
      match run () with
      | None -> false
      | Some again ->
          (* The metrics simulate the load that ships: the sized image shifts nothing. *)
          let named id =
            List.filter (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = id) first.findings
          in
          first.sized = 1 && again.sized = 1
          && pages first = pages again
          && List.length (named "perf.images") = 1
          && (not
                (List.exists
                   (fun (d : Diagnostic.t) -> String.starts_with ~prefix:"CLS" d.message)
                   first.findings))
          && List.exists
               (fun (_, b) ->
                 Text.contains b {|alt=Unsized width=64 height=48|}
                 && Text.contains b {|alt=Half width=64>|})
               (pages first))

let%test
    "a blocking stylesheet ships its first screen's rules inline, verified [budget 600ms: one \
     compile, styled twice]" =
  let css =
    ".hero{min-height:60vh;background:#123;color:#fff}.hero h1{font-size:2.5rem}.far{padding:4rem}"
    ^ String.concat "" (List.init 300 (fun k -> Printf.sprintf ".u%d{color:#%03x}" k k))
  in
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
          );
          ("page.css", css);
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title></head><body><main><section class="hero"><h1>The offer</h1><a href="#far">Read on</a></section><div style="height:2000px"></div><section class="far" id="far"><p>Later</p></section></main></body></html>|}
          );
        ]
  with
  | Some r ->
      let page =
        List.find_map
          (fun (o : Output.t) ->
            match o.body with Bytes b when Lfm_base.Text.contains b "<main>" -> Some b | _ -> None)
          r.outputs
      in
      r.critical = 1
      && (match page with
        | Some b ->
            let has = Lfm_base.Text.contains b in
            has "<style>.hero{"
            && has "media=print onload=\"this.media="
            && has "<noscript><link rel=stylesheet"
            && not (has ".u17{")
        | None -> false)
      (* The style rules ran on the page as it ships: its model lines up with the inserted rules. *)
      && not
           (List.exists
              (fun (f : Lfm_base.Diagnostic.t) ->
                List.mem
                  (Lfm_base.Rule_id.to_string f.rule)
                  [ "critical.split"; "build.engine"; "lfm.internal" ])
              r.findings)
  | None -> false

let%test
    "a split that would change the first screen keeps the stylesheet blocking, and says why \
     [budget 600ms: one compile, styled twice]" =
  let css =
    "body{margin:0}.row{display:grid;grid-template-columns:1fr \
     auto}.wide{width:300px}.top{background:#123;color:#fff}"
    ^ String.concat "" (List.init 300 (fun k -> Printf.sprintf ".u%d{color:#%03x}" k k))
  in
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
          );
          ("page.css", css);
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title></head><body><main class="row"><h1 class="top">The offer</h1><div><div style="height:1200px"></div><p class="wide">Further down</p></div></main></body></html>|}
          );
        ]
  with
  | Some r ->
      r.critical = 0
      && List.exists
           (fun (f : Lfm_base.Diagnostic.t) ->
             Lfm_base.Rule_id.to_string f.rule = "critical.split"
             && Lfm_base.Text.contains f.message "keeps blocking its first paint: at")
           r.findings
  | None -> false

let%test
    "a page's printable renders in the build, a site component included and used; its findings are \
     the build's [budget 400ms: a compile]" =
  Lfm_testkit.with_temp_dir "lfm-printable" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json"
    {|{"url":"https://t.test","language":"de","description":"A test page.","seller":{"name":"Fox"}}|};
  write "_shared/tab/tab.html" {|<b class="tab">{{ label }}</b>|};
  write "a/lfm.json" {|{"title":"Mappe"}|};
  write "a/page.html"
    {|<!doctype html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1></main></body></html>|};
  write "a/deliverables/printable/printable.html"
    {|<section>{{ tab(label=printable.seller) }}<a class="page-ref" href="#nope"></a></section>|};
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      List.length r.deliverables = 1
      && (not
            (List.exists
               (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "template.unused")
               r.findings))
      && List.exists
           (fun (d : Diagnostic.t) ->
             Rule_id.to_string d.rule = "printable.refs"
             && d.message = "Nothing has the id \"nope\"."
             &&
             match d.location with
             | Some l -> Filename.basename l.file = "printable.html"
             | None -> false)
           r.findings
  | Error _ -> false

let%test
    "a printable sold on its page ships its PDFs and download page at its path; no settings, or a \
     page naming it, is an error [budget 1000ms: three compiles, two printed]" =
  Lfm_testkit.with_temp_dir "lfm-sell" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  let page body =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1>|}
    ^ body ^ {|</main></body></html>|}
  in
  write "lfm-root.json" {|{"url":"https://t.test","language":"en","description":"A test page."}|};
  write "plan/page.html" (page "");
  write "plan/deliverables/printable/printable.html"
    "<section><h1>Plan</h1><p>Write here.</p></section>";
  let run cfg =
    write "plan/lfm.json" cfg;
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p ->
        let r = compile p in
        ( List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) r.findings,
          List.map (fun (o : Output.t) -> o.path) r.outputs )
    | Error _ -> ([ "discover" ], [])
  in
  let no_path, _ = run {|{"title":"Plan"}|} in
  let ok, outputs =
    run {|{"title":"Plan","deliverables":{"printable":{"path":"q7m2xk9vbp4tw8rn"}}}|}
  in
  write "plan/page.html" (page {|<a href="/q7m2xk9vbp4tw8rn/">free</a>|});
  let leak, _ = run {|{"title":"Plan","deliverables":{"printable":{"path":"q7m2xk9vbp4tw8rn"}}}|} in
  List.mem "printable.config" no_path
  && (not (List.mem "deliver.path" ok))
  && List.mem "q7m2xk9vbp4tw8rn/index.html" outputs
  && List.mem "q7m2xk9vbp4tw8rn/plan-a4.pdf" outputs
  && List.mem "deliver.leak" leak

let%test
    "a spreadsheet sold on its page ships its .xlsx files and download page at its path; no \
     config, or a page naming the path, is an error [budget 1500ms: three compiles, eight \
     workbooks written and verified]" =
  Lfm_testkit.with_temp_dir "lfm-sheet" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  let page body =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1>|}
    ^ body ^ {|</main></body></html>|}
  in
  write "lfm-root.json" {|{"url":"https://t.test","language":"en","description":"A test page."}|};
  write "budget/page.html" (page "");
  write "budget/deliverables/spreadsheet/workbook.json"
    {|{"editions":[{"key":"en","language":"en","currency":"USD"}],"today":"2026-10-19","sheets":[
{"key":"data","name":"Data","kind":"table","rows":3,"columns":[{"key":"n","title":"N","type":"number"},{"key":"t","title":"T","type":"number","formula":"=[.n]*2"}],"seed":[{"n":1}]},
{"key":"calc","name":"Calc","kind":"report","cells":[{"at":"B2","formula":"=SUM([data.n])","name":"total"}]}],
"datasets":{"example":{"tables":{"data":[{"n":4}]}}},"expect":{"empty":{"total":1},"example":{"total":4}}}|};
  let run cfg =
    write "budget/lfm.json" cfg;
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p ->
        let r = compile p in
        ( List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) r.findings,
          List.map (fun (o : Output.t) -> o.path) r.outputs,
          r.deliverables )
    | Error _ -> ([ "discover" ], [], [])
  in
  let none, _, _ = run {|{"title":"Budget"}|} in
  let cfg = {|{"title":"Budget","deliverables":{"spreadsheet":{"path":"q7m2xk9vbp4tw8rn"}}}|} in
  let ok, outputs, deliverables = run cfg in
  write "budget/page.html" (page {|<a href="/q7m2xk9vbp4tw8rn/">free</a>|});
  let leak, _, _ = run cfg in
  List.mem "spreadsheet.config" none
  && (not
        (List.exists
           (fun r ->
             List.mem r
               [
                 "spreadsheet.config";
                 "spreadsheet.package";
                 "spreadsheet.compat";
                 "spreadsheet.formulas";
                 "spreadsheet.workbook";
                 "config.unknown-key";
               ])
           ok))
  && List.mem "q7m2xk9vbp4tw8rn/index.html" outputs
  && List.mem "q7m2xk9vbp4tw8rn/spreadsheet-en.xlsx" outputs
  && List.mem "q7m2xk9vbp4tw8rn/spreadsheet-en-example.xlsx" outputs
  && List.exists (fun (d : deliverable) -> d.kind = Lfm_deliver.Kind.Spreadsheet) deliverables
  && List.mem "deliver.leak" leak

let%test
    "testdata/budget compiles to everything a buyer and a shop see: on its page the files, start \
     guides and download page; in shops a package per language with its images and guides; \
     previews for lfm dev either way [budget 6000ms: two compiles, eight workbooks, four start \
     guides and seven listing images]" =
  Lfm_testkit.with_temp_dir "lfm-sheet-out" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json"
    {|{"url":"https://t.test","language":"en","description":"A test page.","seller":{"name":"Fox & Co"}}|};
  write "budget/page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1></main></body></html>|};
  List.iter
    (fun f ->
      match Fs.read (Filename.concat "../spreadsheet/testdata/budget" f) with
      | Some s -> write ("budget/deliverables/spreadsheet/" ^ f) s
      | None -> failwith f)
    [ "workbook.json"; "concept.md"; "listing.md"; "listing.de.md" ];
  let sheets =
    {|"sheets":{"en":"https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit","en-example":"https://docs.google.com/spreadsheets/d/2AbCdEfGhIjKlMnOpQrStUvWxYz/edit","de":"https://docs.google.com/spreadsheets/d/3AbCdEfGhIjKlMnOpQrStUvWxYz/edit","de-example":"https://docs.google.com/spreadsheets/d/4AbCdEfGhIjKlMnOpQrStUvWxYz/edit"}|}
  in
  let run cfg =
    write "budget/lfm.json" cfg;
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p -> Some (compile p)
    | Error _ -> None
  in
  let paths l = List.map (fun (o : Output.t) -> o.path) l in
  let body l path =
    match List.find_opt (fun (o : Output.t) -> o.path = path) l with
    | Some { body = Bytes b; _ } -> b
    | _ -> ""
  in
  let quiet (r : result) =
    List.filter
      (fun (d : Diagnostic.t) ->
        String.starts_with ~prefix:"spreadsheet." (Rule_id.to_string d.rule)
        && d.severity = Severity.Error)
      r.findings
    = []
  in
  match
    ( run
        ({|{"title":"Budget","deliverables":{"spreadsheet":{"path":"q7m2xk9vbp4tw8rn","version":"1.0",|}
       ^ sheets ^ "}}}"),
      run ({|{"title":"Budget","deliverables":{"spreadsheet":{"sell":"shops",|} ^ sheets ^ "}}}") )
  with
  | Some page, Some shops ->
      let o = paths page.outputs and d = paths shops.distribution in
      let index = body page.outputs "q7m2xk9vbp4tw8rn/index.html" in
      quiet page && quiet shops
      && List.for_all
           (fun f -> List.mem ("q7m2xk9vbp4tw8rn/" ^ f) o)
           [
             "index.html";
             "paycheck-monthly-budget-en.xlsx";
             "paycheck-monthly-budget-en-example.xlsx";
             "paycheck-monthly-budget-en-start.pdf";
             "haushaltsbuch-de-start.pdf";
           ]
      && Text.contains index "Make my Google Sheets copy (EN)"
      && Text.contains index "Start guide DE (PDF)"
      && List.mem "budget/spreadsheet/en.html" (paths page.previews)
      && List.mem "budget/spreadsheet/de-example.html" (paths page.previews)
      && page.distribution = []
      && List.for_all
           (fun f -> List.mem ("budget/spreadsheet/" ^ f) d)
           [
             "en/paycheck-monthly-budget-en.xlsx";
             "en/paycheck-monthly-budget-en-example.xlsx";
             "de/haushaltsbuch-de-start.pdf";
             "en/images/01-dashboard.jpg";
             "en/images/07-works-with.jpg";
             "de/images/01-uebersicht.jpg";
             "en/stores/etsy.md";
             "en/stores/gumroad.md";
             "en/stores/payhip.md";
             "de/stores/ko-fi.md";
             "en/README.md";
             "de/README.md";
           ]
      && Text.contains
           (body shops.distribution "budget/spreadsheet/en/stores/etsy.md")
           "Designed by a seller"
      (* No shop's description mentions AI. *)
      && List.for_all
           (fun p ->
             let g = body shops.distribution p in
             let d =
               String.sub g 0 (Option.value ~default:(String.length g) (Text.find g "## Before"))
             in
             (not (Text.contains d " AI " || Text.contains d " KI"))
             (* The declared use goes to the shop's own questions, as the guide says. *)
             && Text.contains g "AI use, for the shop's own questions")
           [
             "budget/spreadsheet/en/stores/etsy.md";
             "budget/spreadsheet/de/stores/etsy.md";
             "budget/spreadsheet/en/stores/gumroad.md";
             "budget/spreadsheet/en/stores/payhip.md";
             "budget/spreadsheet/de/stores/ko-fi.md";
           ]
      && Text.contains (body shops.distribution "budget/spreadsheet/de/stores/etsy.md") "12.00 EUR"
      && not (List.exists (fun p -> String.ends_with ~suffix:".xlsx" p) (paths shops.outputs))
  | _ -> false

(* A page with the example paper, its lfm.json and its page.html. *)
let%fixture with_paper ?(budget = false) ?(papers = [ "paper" ]) ~cfg ~body f =
  Lfm_testkit.with_temp_dir "lfm-goods" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  let src = "../paper/testdata/example" in
  List.iter
    (fun folder ->
      List.iter
        (fun rel ->
          match Fs.read (Filename.concat src rel) with
          | Some s -> write ("deliverables/" ^ folder ^ "/" ^ rel) s
          | None -> failwith rel)
        (Fs.files_under src))
    papers;
  if budget then
    List.iter
      (fun rel ->
        match Fs.read (Filename.concat "../spreadsheet/testdata/budget" rel) with
        | Some s -> write ("deliverables/spreadsheet/" ^ rel) s
        | None -> failwith rel)
      (Fs.files_under "../spreadsheet/testdata/budget");
  let run cfg body =
    write "lfm.json"
      ({|{"title":"Deflate Levels","url":"https://t.test","language":"en","description":"A short empirical paper.","seller":{"name":"Riverside Systems Lab"},|}
     ^ cfg ^ "}");
    write "page.html"
      ({|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1>|}
     ^ body ^ "</main></body></html>");
    match Lfm_site.Discover.discover Project.fs root with
    | Error _ -> failwith "discover"
    | Ok p -> compile p
  in
  f (run cfg body) run

let%fixture rules (r : result) =
  List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) r.findings

let%fixture paths (r : result) = List.map (fun (o : Output.t) -> o.path) r.outputs

let%fixture body (r : result) path =
  List.find_map
    (fun (o : Output.t) -> match o.body with Bytes b when o.path = path -> Some b | _ -> None)
    r.outputs

let%test
    "a free paper is a page of the site: public, in the sitemap, linked from the page, an orphan \
     until it is, and never priced [budget 2500ms: three compiles of a printed paper]" =
  with_paper ~cfg:{|"deliverables":{"paper":{"sell":"free","path":"deflate-paper"}}|}
    ~body:{|<p><a href="/deflate-paper/">Read the paper</a></p>|}
  @@ fun r run ->
  let page = Option.value ~default:"" (body r "deflate-paper/index.html") in
  let sitemap = Option.value ~default:"" (body r "sitemap.xml") in
  let unlinked = run {|"deliverables":{"paper":{"sell":"free","path":"deflate-paper"}}|} "" in
  let priced =
    run
      {|"offers":{"p":{"price":{"amountMinor":900,"currency":"EUR"}}},"deliverables":{"paper":{"sell":"free","path":"deflate-paper","offer":"p"}}|}
      ""
  in
  (not
     (List.exists
        (fun x -> List.mem x [ "links.unknown"; "links.orphan"; "deliver.leak"; "deliver.path" ])
        (rules r)))
  && List.mem "deflate-paper/how-much-do-the-higher-deflate-levels-buy.pdf" (paths r)
  && Text.contains page {|<link rel="canonical" href="https://t.test/deflate-paper/">|}
  && Text.contains page {|"@type":"ScholarlyArticle"|}
  && Text.contains page
       {|<meta name="citation_pdf_url" content="https://t.test/deflate-paper/how-much-do-the-higher-deflate-levels-buy.pdf">|}
  && Text.contains page {|<a href="/">More from |}
  && (not (Text.contains page "noindex"))
  && Text.contains sitemap "<loc>https://t.test/deflate-paper/</loc>"
  && List.mem "links.orphan" (rules unlinked)
  && List.mem "paper.config" (rules priced)

let%test
    "a page holds two products of one kind by their folders: one sold, one free, each with its own \
     settings, and a bundle names one by its folder [budget 3000ms: two compiles of two printed \
     papers]" =
  with_paper ~papers:[ "paper"; "paper-sample" ]
    ~cfg:
      {|"deliverables":{"paper":{"path":"p4k8qz2vbx7kw9rn3hcd"},"paper-sample":{"sell":"free","path":"deflate-sample"}}|}
    ~body:{|<p><a href="/deflate-sample/">A free sample</a></p>|}
  @@ fun r run ->
  let bundled =
    run
      {|"deliverables":{"paper":{"sell":"bundle"},"paper-sample":{"sell":"bundle"},"bundle-both":{"name":"Both","path":"b7m2x9q4w8e3r6t5y1u0","units":["paper-sample","paper"]}}|}
      ""
  in
  List.mem "p4k8qz2vbx7kw9rn3hcd/index.html" (paths r)
  && List.mem "deflate-sample/index.html" (paths r)
  && (not
        (List.exists
           (fun x ->
             List.mem x [ "config.invalid"; "deliver.path"; "links.unknown"; "links.orphan" ])
           (rules r)))
  && List.length
       (List.filter (fun (d : deliverable) -> d.kind = Lfm_deliver.Kind.Paper) r.deliverables)
     = 2
  && List.mem "b7m2x9q4w8e3r6t5y1u0/index.html" (paths bundled)
  && not (List.exists (fun x -> String.starts_with ~prefix:"bundle." x) (rules bundled))

let%test
    "a bundle sells its units' files on one download page, each under its name; a unit sold only \
     in the bundle ships nowhere else, and a bundle of one is an error [budget 4000ms: three \
     compiles of a paper and a workbook]" =
  with_paper ~budget:true
    ~cfg:
      {|"deliverables":{"paper":{"sell":"bundle"},"spreadsheet":{"path":"s7m2x9q4w8e3r6t5y1u0"},"bundle":{"name":"Deflate Kit","path":"b7m2x9q4w8e3r6t5y1u0"}}|}
    ~body:""
  @@ fun r run ->
  let page = Option.value ~default:"" (body r "b7m2x9q4w8e3r6t5y1u0/index.html") in
  let one =
    run
      {|"deliverables":{"paper":{"sell":"bundle"},"spreadsheet":{"path":"s7m2x9q4w8e3r6t5y1u0"},"bundle":{"name":"Kit","units":["paper"],"path":"b7m2x9q4w8e3r6t5y1u0"}}|}
      ""
  in
  let orphaned =
    run {|"deliverables":{"paper":{"sell":"bundle"},"spreadsheet":{"path":"s7m2x9q4w8e3r6t5y1u0"}}|}
      ""
  in
  let leaked =
    run
      {|"deliverables":{"paper":{"sell":"bundle"},"spreadsheet":{"path":"s7m2x9q4w8e3r6t5y1u0"},"bundle":{"name":"Deflate Kit","path":"b7m2x9q4w8e3r6t5y1u0"}}|}
      {|<a href="/b7m2x9q4w8e3r6t5y1u0/">kit</a>|}
  in
  (not
     (List.exists (fun x -> String.starts_with ~prefix:"bundle." x || x = "deliver.path") (rules r)))
  && List.mem "b7m2x9q4w8e3r6t5y1u0/how-much-do-the-higher-deflate-levels-buy.pdf" (paths r)
  && List.exists
       (fun p ->
         String.starts_with ~prefix:"b7m2x9q4w8e3r6t5y1u0/" p && Filename.check_suffix p ".xlsx")
       (paths r)
  && List.exists (fun p -> String.starts_with ~prefix:"s7m2x9q4w8e3r6t5y1u0/" p) (paths r)
  && (not
        (List.exists
           (fun p ->
             Filename.check_suffix p ".pdf"
             && (not (String.starts_with ~prefix:"b7m2x9q4w8e3r6t5y1u0/" p))
             && not (String.starts_with ~prefix:"s7m2x9q4w8e3r6t5y1u0/" p))
           (paths r)))
  && Text.contains page "<h2>How Much Do the Higher DEFLATE Levels Buy?</h2>"
  && Text.contains page "noindex"
  && List.exists
       (fun (d : deliverable) -> d.kind = Lfm_deliver.Kind.Bundle && d.name = "Deflate Kit")
       r.deliverables
  && List.mem "bundle.config" (rules one)
  && List.mem "bundle.config" (rules orphaned)
  && List.mem "deliver.leak" (rules leaked)

let%test
    "a paper compiles to its download page, PDF, web version and references behind its path, with \
     previews for lfm dev and the deliverable's pages in the report [budget 1500ms: one paper \
     checked, printed and proven]" =
  Lfm_testkit.with_temp_dir "lfm-paper-out" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm.json"
    {|{"title":"How Much Do the Higher DEFLATE Levels Buy?","url":"https://t.test","language":"en","description":"A short empirical paper.","seller":{"name":"Riverside Systems Lab"},"deliverables":{"paper":{"path":"p4k8qz2vbx7kw9rn3hcd"}}}|};
  write "page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1></main></body></html>|};
  let src = "../paper/testdata/example" in
  List.iter
    (fun rel ->
      match Fs.read (Filename.concat src rel) with
      | Some s -> write ("deliverables/paper/" ^ rel) s
      | None -> failwith rel)
    (Fs.files_under src);
  match Lfm_site.Discover.discover Project.fs root with
  | Error _ -> false
  | Ok p ->
      let r = compile p in
      let paths = List.map (fun (o : Output.t) -> o.path) r.outputs in
      let paper_findings =
        List.filter
          (fun (d : Diagnostic.t) -> String.starts_with ~prefix:"paper." (Rule_id.to_string d.rule))
          r.findings
      in
      List.iter (fun (d : Diagnostic.t) -> prerr_endline d.message) paper_findings;
      paper_findings = []
      && List.for_all
           (fun f -> List.mem ("p4k8qz2vbx7kw9rn3hcd/" ^ f) paths)
           [
             "index.html";
             "how-much-do-the-higher-deflate-levels-buy.pdf";
             "how-much-do-the-higher-deflate-levels-buy.html";
             "references.bib";
           ]
      && List.mem "paper/paper.html" (List.map (fun (o : Output.t) -> o.path) r.previews)
      && List.exists
           (fun (d : deliverable) ->
             d.kind = Lfm_deliver.Kind.Paper
             &&
             match d.editions with
             | [ (pdf, n) ] -> n > 0 && Filename.check_suffix pdf ".pdf"
             | _ -> false)
           r.deliverables

(* A valid RGB PNG of [w] × [h] grey pixels, with [chunks] (type, data) after its header: what the
   image engines read and encode as a real file. *)
let%fixture png ?(chunks = []) w h =
  let be32 n = String.init 4 (fun k -> Char.chr ((n lsr (8 * (3 - k))) land 0xff)) in
  let chunk kind data =
    be32 (String.length data)
    ^ kind ^ data
    ^ be32 (Int32.to_int (Zip.crc32 (kind ^ data)) land 0xffffffff)
  in
  let raw = String.concat "" (List.init h (fun _ -> "\000" ^ String.make (3 * w) '\128')) in
  let adler =
    let a = ref 1 and b = ref 0 in
    String.iter
      (fun c ->
        a := (!a + Char.code c) mod 65521;
        b := (!b + !a) mod 65521)
      raw;
    (!b lsl 16) lor !a
  in
  let n = String.length raw in
  let stored =
    "\x78\x01\x01"
    ^ String.init 2 (fun k -> Char.chr ((n lsr (8 * k)) land 0xff))
    ^ String.init 2 (fun k -> Char.chr ((lnot n lsr (8 * k)) land 0xff))
    ^ raw ^ be32 adler
  in
  "\x89PNG\r\n\x1a\n"
  ^ chunk "IHDR" (be32 w ^ be32 h ^ "\008\002\000\000\000")
  ^ String.concat "" (List.map (fun (k, d) -> chunk k d) chunks)
  ^ chunk "IDAT" stored ^ chunk "IEND" ""

let%test
    "an image whose metadata says generated is held to the concept, cold and from the index \
     [budget 1500ms: two compiles with images encoded]" =
  Lfm_testkit.with_temp_dir "lfm-made" @@ fun root ->
  let xmp =
    "XML:com.adobe.xmp\000\000\000\000\000<x:xmpmeta><rdf:Description \
     Iptc4xmpExt:DigitalSourceType=\"http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia\"/></x:xmpmeta>"
  in
  Fs.write_atomic (Filename.concat root "founder.png") (png ~chunks:[ ("iTXt", xmp) ] 8 6);
  Fs.write_atomic (Filename.concat root "sky.png") (png ~chunks:[ ("iTXt", xmp) ] 8 6);
  Fs.write_atomic (Filename.concat root "plain.png") (png 8 6);
  Fs.write_atomic (Filename.concat root "lfm.json")
    {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev"}|};
  Fs.write_atomic
    (Filename.concat root "page.html")
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>x</p><img src="founder.png" alt="Our founder at the bench" width="8" height="6"><img src="sky.png" alt="Stars over a field" width="8" height="6"><img src="plain.png" alt="The baker at work" width="8" height="6"></main></body></html>|};
  let generated () =
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p ->
        let r = compile p in
        List.filter_map
          (fun (d : Diagnostic.t) ->
            if Rule_id.to_string d.rule = "images.generated" then Some d.message else None)
          r.findings
    | Error _ -> [ "no project" ]
  in
  let cold = generated () and warm = generated () in
  cold = warm
  &&
  match cold with
  | [ m ] ->
      Text.contains m "founder"
      && Text.contains m "XMP DigitalSourceType: trainedAlgorithmicMedia"
      && Text.contains m "shows a person (\"founder\")"
  | _ -> false

(* Keep one uninterrupted sequence of warm runs. Its oracle runs the same pipeline outside
   Stage.run, so it neither reads nor populates the incremental memory. *)
let%fixture edit_sequence seed par =
  Lfm_testkit.with_temp_dir "lfm-edits" @@ fun root ->
  let file = Filename.concat root in
  let changes = ref [] in
  let changed rel = changes := file rel :: !changes in
  let write rel s =
    changed rel;
    Fs.write_atomic (file rel) s
  in
  let day = ref (Lfm_research.Day.carry 2026 12 15) in
  let html text =
    {|<!doctype html><html lang="en"><head><title>{{ page.title }}</title></head><body><main><h1>{{ page.title }}</h1>|}
    ^ text ^ "</main></body></html>"
  in
  let add name =
    write (name ^ "/lfm.json") (Printf.sprintf {|{"title":"Page %s"}|} name);
    write (name ^ "/page.html") (html "{{ card() }}")
  in
  write "lfm-root.json" {|{"url":"https://edit.test","language":"en","description":"Test page."}|};
  write "_shared/card/card.html" "<article>{{ tag() }}</article>";
  write "_shared/tag/tag.html" "<p>Today</p>";
  List.iter add [ "a"; "b"; "c"; "d"; "e"; "f"; "g"; "h" ];
  write "a/page.html" (html {|{% for p in site.pages %}<p>{{ p.title }}</p>{% endfor %}|});
  write "b/page.html" (html {|<img src="pic.png" alt="">|});
  write "b/pic.png" (png 6 4);
  write "c/page.css" {|@import "./ink.css";|};
  write "c/ink.css" "p{color:red}";
  let warm () =
    Stage.run ~scope:root ~ambient:(ambient !day) @@ fun () ->
    Stage.snapshot (Snapshot.events ~root ~skip:[] !changes);
    changes := [];
    compile ~par ~today:!day (Result.get_ok (Project.discover root))
  in
  let answer (r : result) =
    let outputs = List.map (fun (o : Output.t) -> (o.path, Output.read o.body)) in
    ( List.map (fun d -> Json.to_string (Diagnostic.to_json d)) r.findings,
      outputs r.outputs,
      outputs r.distribution,
      outputs r.previews,
      r.briefs,
      r.scored,
      r.pages,
      r.partial,
      r.deliverables,
      r.hinted,
      r.sized,
      r.critical )
  in
  let check label =
    let actual = warm () in
    let expected = pipeline ~par ~today:!day (Result.get_ok (Discover.discover Project.fs root)) in
    if answer actual <> answer expected then failwith ("incremental difference after " ^ label);
    if label = "midnight" && actual.verified <> expected.verified then failwith "stale date"
  in
  check "initial build";
  let random = Random.State.make [| seed |] in
  let edit rel text () =
    write rel text;
    check rel
  in
  let edits =
    [
      edit "e/page.html" (html "<p>After</p>");
      edit "_shared/tag/tag.html" "<p>Tomorrow</p>";
      edit "g/lfm.json" {|{"title":"Updated"}|};
      edit "b/pic.png" (png 9 5);
      edit "c/ink.css" "p{color:tan}";
      edit "e/concept.md" "# Concept";
      (fun () ->
        write "f/data.json" "[1]";
        edit "f/page.js" {|import data from './data.json'; console.log(data)|} ();
        edit "f/data.json" "[2]" ());
      (fun () ->
        add "new";
        check "added";
        Sys.rename (file "new") (file "moved");
        changed "new";
        changed "moved";
        check "renamed";
        Fs.rm_rf (file "moved");
        changed "moved";
        check "removed");
      (fun () ->
        day := Lfm_research.Day.add !day 1;
        check "midnight");
      (fun () ->
        let pending = Atomic.make true in
        let during path _ =
          if path = file "d/page.css" && Atomic.compare_and_set pending true false then
            write "d/page.html" (html "<p>Saved again</p>")
        in
        write "d/page.html" (html "<p>Saving</p>");
        write "d/page.css" "p{color:red}";
        ignore (Fs.observing_with (Some during) warm);
        if Atomic.get pending then failwith "edit did not run";
        check "rewrite during compile");
    ]
  in
  List.map (fun f -> (Random.State.bits random, f)) edits
  |> List.sort (fun (a, _) (b, _) -> Int.compare a b)
  |> List.iter (fun (_, f) -> f ());
  Stage.forget root;
  true

let%prop
    "after every edit a warm site equals a cold compile on one and all domains [budget 20000ms: \
     116 site compiles, images and scripts]" =
  Fennec_hunt_prop.forall ~count:2 (Fennec_hunt_prop.Gen.int_range 0 1000000) (fun seed ->
      edit_sequence seed Lfm_par.sequential && Lfm_par.run (edit_sequence seed))
