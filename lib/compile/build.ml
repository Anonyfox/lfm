open Lfm_base
open Lfm_site

type output = Output.t

type result = {
  pages : int;
  outputs : output list;
  findings : Diagnostic.t list;
  partial : bool;
  cache : (string * string list) option;
  encoded : int * float;
}

let output_dir : Discover.project -> string = function
  | Standalone p -> Filename.concat p.dir "output"
  | Site { root; _ } -> Filename.concat root "_output"

let read file =
  try Some (In_channel.with_open_bin file In_channel.input_all) with Sys_error _ -> None

let finding rule file message fix : Diagnostic.t =
  {
    rule = Rule_id.v rule;
    severity = Severity.Error;
    location = Some { file; line = 1; column = 1 };
    message;
    fix;
  }

(* Components: each named as a template identifier, parsed, structured, and its inputs inferred. *)
let components root names =
  List.fold_left
    (fun (acc, errs) name ->
      let dir = Filename.concat (Filename.concat root "_shared") name in
      let file = Filename.concat dir (name ^ ".html") in
      match Lfm_tmpl.Check.component_name name with
      | Error (what, fix) -> (acc, finding "component.name" dir what fix :: errs)
      | Ok () -> (
          match read file with
          | None ->
              ( acc,
                finding "component.missing" file
                  (Printf.sprintf "_shared/%s/ has no %s.html." name name)
                  (Printf.sprintf "Add %s.html, or remove the folder." name)
                :: errs )
          | Some src -> (
              match Result.bind (Lfm_tmpl.Parser.parse ~file src) Lfm_tmpl.Structure.build with
              | Error d -> (acc, d :: errs)
              | Ok nodes -> (
                  match Lfm_tmpl.Check.infer ~name ~file nodes with
                  | Ok c -> (c :: acc, errs)
                  | Error ds -> (acc, ds @ errs)))))
    ([], []) names

let compile ?(par = Lfm_par.sequential) (project : Discover.project) =
  let pages, comp_names, root =
    match project with
    | Standalone p -> ([ p ], [], None)
    | Site { pages; components; root; _ } -> (pages, components, Some root)
  in
  let scope = match project with Standalone p -> [ p.path ] | Site { scope; _ } -> scope in
  let comps, comp_errs = match root with Some r -> components r comp_names | None -> ([], []) in
  let root_cfg, root_errs =
    match Project.root_config project with Ok c -> (c, []) | Error ds -> (None, ds)
  in
  (* Every page's config, in scope or not: site.pages and the links need the whole site. *)
  let configs =
    Prof.stage "configs" @@ fun () ->
    Lfm_par.map par (fun p -> (p, Project.config ?root:root_cfg project p)) pages
  in
  let cfg_errs =
    List.concat_map (fun (_, r) -> match r with Error ds -> ds | Ok _ -> []) configs
  in
  let loaded =
    List.filter_map
      (fun (page, r) -> match r with Ok config -> Some { Model.page; config } | Error _ -> None)
      configs
  in
  let model = Prof.stage "model" (fun () -> Model.build ~root:root_cfg loaded) in
  let slash = match loaded with p :: _ -> Model.slash root_cfg p.config | [] -> true in
  (* The site's shape is the same for every page: computed once. *)
  let site_shape = Lfm_tmpl.Check.shape_of model.site in
  let read_fields = Hashtbl.create 128 in
  List.iter
    (fun (c : Lfm_tmpl.Check.component) ->
      List.iter (fun f -> Hashtbl.replace read_fields f ()) (Lfm_tmpl.Check.fields c.nodes))
    comps;
  (* A page's render returns the config fields it reads: pages render in parallel and share nothing
     mutable. *)
  let render_page ((p : Discover.page), page_v) =
    let used = ref [] and fields = ref [] in
    let result =
      let file = Filename.concat p.dir "page.html" in
      match read file with
      | None when Sys.file_exists file ->
          Error
            [
              finding "page.missing" file "page.html cannot be read."
                "Check the file's permissions.";
            ]
      | None ->
          Error
            [
              finding "page.missing" file "The page has no page.html."
                "Add page.html, the page's template.";
            ]
      | Some src -> (
          match Result.bind (Lfm_tmpl.Parser.parse ~file src) Lfm_tmpl.Structure.build with
          | Error d -> Error [ d ]
          | Ok nodes -> (
              fields := Lfm_tmpl.Check.fields nodes;
              match
                Lfm_tmpl.Check.page ~file ~page:page_v ~site:site_shape ~components:comps nodes
              with
              | _ :: _ as ds -> Error ds
              | [] -> (
                  let env =
                    {
                      Lfm_tmpl.Render.globals = [ ("page", page_v); ("site", model.site) ];
                      components =
                        List.map
                          (fun (c : Lfm_tmpl.Check.component) ->
                            ( c.name,
                              { Lfm_tmpl.Render.nodes = c.nodes; uses_caller = c.uses_caller } ))
                          comps;
                      site = model.site;
                      record = (fun n -> if not (List.mem n !used) then used := n :: !used);
                      origin = "";
                    }
                  in
                  match Lfm_tmpl.Render.render env ~file nodes with
                  | Ok html -> Ok (html, !used)
                  | Error d -> Error [ d ])))
    in
    (!fields, result)
  in
  let scope_set = Hashtbl.create 64 in
  List.iter (fun s -> Hashtbl.replace scope_set s ()) scope;
  let in_scope (p : Discover.page) = Hashtbl.mem scope_set p.path in
  let mode =
    Assets.mode_of
      (match root_cfg with
      | Some _ -> root_cfg
      | None -> Option.map (fun (l : Model.page_in) -> l.config) (List.nth_opt loaded 0))
  in
  (* Every page renders: links and fragments need the whole site. Only the scope reports and ships. *)
  let rendered =
    Prof.stage "render" (fun () ->
        if root_errs <> [] || model.findings <> [] then []
        else
          Lfm_par.map par
            (fun ((p : Discover.page), v) ->
              let fields, r = render_page (p, v) in
              (p, v, fields, r))
            model.pages)
  in
  List.iter
    (fun (_, _, fields, _) -> List.iter (fun f -> Hashtbl.replace read_fields f ()) fields)
    rendered;
  let rendered = List.map (fun (p, v, _, r) -> (p, v, r)) rendered in
  (* CSS and JS for every rendered page: one Lightning CSS and one esbuild call (6.1, 6.2). *)
  let base0 =
    Model.base_url
      (match root_cfg with
      | Some _ -> root_cfg
      | None -> Option.map (fun (l : Model.page_in) -> l.config) (List.nth_opt loaded 0))
  in
  let base_path =
    match String.index_from_opt base0 (min (String.length base0) 8) '/' with
    | Some i -> String.sub base0 i (String.length base0 - i) ^ "/"
    | None -> "/"
  in
  (* Per page, each config string and the folder of the file that supplied it (5.4). *)
  let config_dirs =
    let t = Hashtbl.create 64 in
    List.iter
      (fun (l : Model.page_in) ->
        let strings = Hashtbl.create 32 in
        let rec walk (c : Config.t) =
          match c.value with
          | String s ->
              let d = Filename.dirname c.origin.file in
              let prev = Option.value ~default:[] (Hashtbl.find_opt strings s) in
              if not (List.mem d prev) then Hashtbl.replace strings s (prev @ [ d ])
          | Array l -> List.iter walk l
          | Object l -> List.iter (fun (_, (m : Config.member)) -> walk m.v) l
          | _ -> ()
        in
        walk l.config;
        Hashtbl.replace t l.page.path strings)
      loaded;
    fun path s ->
      match Hashtbl.find_opt t path with
      | Some strings -> Option.value ~default:[] (Hashtbl.find_opt strings s)
      | None -> []
  in
  let assets =
    Prof.stage "assets" (fun () ->
        Assets.assemble ~par ~mode ~root ~outdir:(output_dir project) ~base_path ~site_url:base0
          ~site:model.site ~site_shape
          ~read:(fun f -> Hashtbl.replace read_fields f ())
          (List.filter_map
             (fun ((p : Discover.page), v, r) ->
               match r with
               | Ok (html, used) ->
                   Some { Assets.page = p; config_dirs = config_dirs p.path; html; value = v; used }
               | Error _ -> None)
             rendered))
  in
  let rendered =
    List.map
      (fun ((p : Discover.page), _, r) ->
        (p, Result.map (fun _ -> Option.value ~default:[] (List.assoc_opt p.path assets.pages)) r))
      rendered
  in
  let canonical (p : Discover.page) = Model.canonical ~slash p.path in
  let link_pages =
    List.filter_map
      (fun ((p : Discover.page), r) ->
        match r with
        | Ok html ->
            Some { Links.path = canonical p; file = Filename.concat p.dir "page.html"; html }
        | Error _ -> None)
      rendered
  in
  (* Every string in the site's config: an external link must be one of them (section 4). *)
  let declared =
    let acc = ref [] in
    let rec walk (c : Config.t) =
      match c.value with
      | String s -> acc := s :: !acc
      | Array l -> List.iter walk l
      | Object l -> List.iter (fun (_, (m : Config.member)) -> walk m.v) l
      | _ -> ()
    in
    Option.iter walk root_cfg;
    List.iter (fun (l : Model.page_in) -> walk l.config) loaded;
    !acc
  in
  let scope_files =
    List.filter_map
      (fun (p : Discover.page) ->
        if in_scope p then Some (Filename.concat p.dir "page.html") else None)
      pages
  in
  let base =
    Model.base_url
      (match root_cfg with
      | Some _ -> root_cfg
      | None -> Option.map (fun (l : Model.page_in) -> l.config) (List.nth_opt loaded 0))
  in
  let link_findings =
    Prof.stage "links" (fun () ->
        Links.check ~par ~base ~slash ~declared link_pages
        |> List.filter (fun (d : Diagnostic.t) ->
            (* Orphans are a whole-site question; a targeted run reports only its own pages' links. *)
            match d.location with
            | Some l ->
                List.mem l.file scope_files
                && (List.length scope = List.length pages
                   || Rule_id.to_string d.rule <> "links.orphan")
            | None -> true))
  in
  let generated =
    (match Links.sitemap ~base link_pages with
      | Some s -> [ { Output.path = "sitemap.xml"; body = Bytes s } ]
      | None -> [])
    @
    match Links.robots ~base with
    | Some s -> [ { Output.path = "robots.txt"; body = Bytes s } ]
    | None -> []
  in
  let empty =
    match project with
    | Site { root; scope = []; _ } ->
        [
          finding "site.empty" root "There are no pages under this folder."
            "Create one with lfm init <name> inside the site.";
        ]
    | _ -> []
  in
  (* The schema: types and required keys per effective config, limits that only tighten, and keys
     nothing reads. A value shared through lfm-root.json is reported once. *)
  let schema =
    Prof.stage "schema" (fun () ->
        let seen = Hashtbl.create 64 in
        let once (d : Diagnostic.t) =
          if Hashtbl.mem seen d then false
          else (
            Hashtbl.add seen d ();
            true)
        in
        let site = root <> None in
        List.concat_map
          (fun (l : Model.page_in) ->
            if not (in_scope l.page) then []
            else
              Schema.validate ~site l.config
              @ (match root_cfg with Some r -> Schema.tighten ~root:r ~page:l.config | None -> [])
              @ Schema.unused ~read:(Hashtbl.mem read_fields) l.config)
          loaded
        |> List.filter once)
  in
  let findings =
    empty @ root_errs @ comp_errs @ cfg_errs @ model.findings @ schema
    @ List.concat_map
        (fun ((p : Discover.page), r) -> match r with Error ds when in_scope p -> ds | _ -> [])
        rendered
    @ link_findings @ assets.findings
  in
  let outputs =
    Prof.stage "serialise" (fun () ->
        List.filter_map
          (fun ((p : Discover.page), r) ->
            match r with Ok html when in_scope p -> Some (p, html) | _ -> None)
          rendered
        |> Lfm_par.map par (fun ((p : Discover.page), html) ->
            {
              Output.path = Model.output_file ~slash p.path;
              body = Bytes (Lfm_tmpl.Html.to_string html);
            })
        |> fun pages -> pages @ generated @ assets.files)
  in
  (* Fixed-URL files: _public/ at the root, public/ in each page, to that page's folder (6.2). *)
  let outputs, public_findings =
    let folders =
      match project with
      | Standalone p -> [ (Filename.concat p.dir "public", "") ]
      | Site { root; pages; _ } ->
          (Filename.concat root "_public", "")
          :: List.map
               (fun (p : Discover.page) ->
                 ( Filename.concat p.dir "public",
                   if p.path = "/" then "" else String.sub p.path 1 (String.length p.path - 1) ^ "/"
                 ))
               pages
    in
    Public.collect
      ~root:(match project with Standalone p -> p.dir | Site { root; _ } -> root)
      ~folders outputs
  in
  {
    pages = List.length scope;
    outputs;
    findings = findings @ public_findings;
    partial = List.length scope < List.length pages;
    cache = Some assets.cache;
    encoded = assets.encoded;
  }

(* ── The result never depends on scheduling ── *)

let%test
    "a compile on every core equals a compile on one, findings included [budget 800ms: two \
     compiles with esbuild]" =
  let root =
    Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "lfm-par-%d" (Unix.getpid ()))
  in
  let write rel s =
    let f = Filename.concat root rel in
    let rec mk d =
      if not (Sys.file_exists d) then (
        mk (Filename.dirname d);
        Sys.mkdir d 0o755)
    in
    mk (Filename.dirname f);
    Out_channel.with_open_bin f (fun oc -> output_string oc s)
  in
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
         {|<!doctype html><html lang="en"><head><title>{{ page.title }}</title></head><body>{{ nav() }}{% call card(title=page.title, href=page.path) %}<p>{{ page.description }}</p>{% endcall %}</body></html>|})
  done;
  let run par =
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p ->
        let r = compile ~par p in
        ( List.map
            (fun (o : Output.t) ->
              ( o.path,
                match o.body with Bytes b -> b | Link f | Copy f -> "file:" ^ Filename.basename f ))
            r.outputs,
          r.findings )
    | Error _ -> ([], [])
  in
  let one = run Lfm_par.sequential in
  let all = Lfm_par.run run in
  let rec rm p =
    if Sys.is_directory p then (
      Array.iter (fun n -> rm (Filename.concat p n)) (Sys.readdir p);
      Sys.rmdir p)
    else Sys.remove p
  in
  rm root;
  fst one <> [] && snd one <> [] && one = all
