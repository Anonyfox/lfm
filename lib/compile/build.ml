open Lfm_base
open Lfm_site

type output = { path : string; bytes : string }
type result = { pages : int; outputs : output list; findings : Diagnostic.t list; partial : bool }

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

(* Does a template place a slot? *)
let rec uses_caller (ns : Lfm_tmpl.Ast.node list) =
  let open Lfm_tmpl.Ast in
  let rec ex e =
    match e.e with
    | Caller -> true
    | Attr (a, _) | Not a | Neg a -> ex a
    | Index (a, b) | Binop (_, a, b) -> ex a || ex b
    | Slice (a, x, y) ->
        ex a || Option.fold ~none:false ~some:ex x || Option.fold ~none:false ~some:ex y
    | List l -> List.exists ex l
    | Map l -> List.exists (fun (_, x) -> ex x) l
    | Cond { cond; then_; else_ } -> ex cond || ex then_ || ex else_
    | Filter { arg; args; kwargs; _ } ->
        ex arg || List.exists ex args || List.exists (fun (_, x) -> ex x) kwargs
    | Test { arg; args; _ } -> ex arg || List.exists ex args
    | Call { kwargs; _ } -> List.exists (fun (_, x) -> ex x) kwargs
    | Str _ | Int _ | Float _ | Bool _ | None_ | Var _ -> false
  in
  List.exists
    (function
      | Text _ -> false
      | Print e -> ex e
      | If { branches; else_; _ } ->
          List.exists (fun (c, b) -> ex c || uses_caller b) branches
          || Option.fold ~none:false ~some:uses_caller else_
      | For { iter; body; empty; _ } ->
          ex iter || uses_caller body || Option.fold ~none:false ~some:uses_caller empty
      | Set { value; _ } -> ex value
      | Call_block { kwargs; body; _ } ->
          List.exists (fun (_, x) -> ex x) kwargs || uses_caller body)
    ns

let components root names =
  List.fold_left
    (fun (acc, errs) name ->
      let file =
        Filename.concat (Filename.concat (Filename.concat root "_shared") name) (name ^ ".html")
      in
      match read file with
      | None ->
          ( acc,
            finding "component.missing" file
              (Printf.sprintf "_shared/%s/ has no %s.html." name name)
              (Printf.sprintf "Add %s.html, or remove the folder." name)
            :: errs )
      | Some src -> (
          match Lfm_tmpl.Parser.parse ~file src with
          | Ok t -> (
              match Lfm_tmpl.Structure.build t with
              | Ok nodes ->
                  ((name, { Lfm_tmpl.Render.nodes; uses_caller = uses_caller t.nodes }) :: acc, errs)
              | Error d -> (acc, d :: errs))
          | Error d -> (acc, d :: errs)))
    ([], []) names

let compile (project : Discover.project) =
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
  let configs = List.map (fun p -> (p, Project.config project p)) pages in
  let cfg_errs =
    List.concat_map (fun (_, r) -> match r with Error ds -> ds | Ok _ -> []) configs
  in
  let loaded =
    List.filter_map
      (fun (page, r) -> match r with Ok config -> Some { Model.page; config } | Error _ -> None)
      configs
  in
  let model = Model.build ~root:root_cfg loaded in
  let slash = match loaded with p :: _ -> Model.slash root_cfg p.config | [] -> true in
  let render_page ((p : Discover.page), page_v) =
    let file = Filename.concat p.dir "page.html" in
    match read file with
    | None when Sys.file_exists file ->
        Error
          [
            finding "page.missing" file "page.html cannot be read." "Check the file's permissions.";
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
            let env =
              {
                Lfm_tmpl.Render.globals = [ ("page", page_v); ("site", model.site) ];
                components = comps;
                site = model.site;
              }
            in
            match Lfm_tmpl.Render.render env ~file nodes with
            | Ok html ->
                Ok { path = Model.output_file ~slash p.path; bytes = Lfm_tmpl.Html.to_string html }
            | Error d -> Error [ d ]))
  in
  let results =
    if root_errs <> [] || model.findings <> [] then []
    else
      List.filter_map
        (fun ((p : Discover.page), v) ->
          if List.mem p.path scope then Some (render_page (p, v)) else None)
        model.pages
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
  let findings =
    empty @ root_errs @ comp_errs @ cfg_errs @ model.findings
    @ List.concat_map (function Error ds -> ds | Ok _ -> []) results
  in
  {
    pages = List.length scope;
    outputs = List.filter_map Result.to_option results;
    findings;
    partial = List.length scope < List.length pages;
  }
