open Lfm_base
open Lfm_site
module V = Lfm_tmpl.Value

type output = { path : string; bytes : string }
type result = { pages : int; outputs : output list; findings : Diagnostic.t list }

let output_dir : Discover.project -> string = function
  | Standalone p -> Filename.concat p.dir "output"
  | Site { root; _ } -> Filename.concat root "_output"

let rec value (c : Config.t) : V.t =
  match c.value with
  | Null -> V.None_
  | Bool b -> V.Bool b
  | Int i -> V.Int i
  | Float f -> V.Float f
  | String s -> V.Str s
  | Array l -> V.List (List.map value l)
  | Object l -> V.Map (List.map (fun (k, (m : Config.member)) -> (k, value m.v)) l)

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

(* The page's URL: the site's base URL plus its path, in the site's one URL style (section 4). *)
let page_url cfg (p : Discover.page) =
  let base = match Config.get cfg [ "url" ] with Some { value = String u; _ } -> u | _ -> "" in
  let slash =
    match Config.get cfg [ "trailingSlash" ] with
    | Some { value = Bool false; _ } -> false
    | _ -> true
  in
  let base =
    if String.length base > 0 && base.[String.length base - 1] = '/' then
      String.sub base 0 (String.length base - 1)
    else base
  in
  if p.path = "/" then base ^ "/" else base ^ p.path ^ if slash then "/" else ""

let out_path cfg (p : Discover.page) =
  let slash =
    match Config.get cfg [ "trailingSlash" ] with
    | Some { value = Bool false; _ } -> false
    | _ -> true
  in
  if p.path = "/" then "index.html"
  else
    let rel = String.sub p.path 1 (String.length p.path - 1) in
    if slash then rel ^ "/index.html" else rel ^ ".html"

let compile (project : Discover.project) =
  let pages, comp_names, root =
    match project with
    | Standalone p -> ([ p ], [], None)
    | Site { pages; components; root } -> (pages, components, Some root)
  in
  let comps, comp_errs = match root with Some r -> components r comp_names | None -> ([], []) in
  (* Every page's config first: site.pages needs them all. *)
  let configs = List.map (fun p -> (p, Project.config project p)) pages in
  let cfg_errs =
    List.concat_map (fun (_, r) -> match r with Error ds -> ds | Ok _ -> []) configs
  in
  let loaded =
    List.filter_map (fun (p, r) -> match r with Ok c -> Some (p, c) | Error _ -> None) configs
  in
  let page_value (p : Discover.page) cfg =
    match value cfg with
    (* In config, url is the site's base; page.url and page.path are derived (5.2). *)
    | V.Map m ->
        V.Map
          (List.filter (fun (k, _) -> k <> "url" && k <> "path") m
          @ [ ("path", V.Str p.path); ("url", V.Str (page_url cfg p)) ])
    | v -> v
  in
  let site = V.Map [ ("pages", V.List (List.map (fun (p, c) -> page_value p c) loaded)) ] in
  let results =
    List.map
      (fun ((p : Discover.page), cfg) ->
        let file = Filename.concat p.dir "page.html" in
        match read file with
        | None ->
            Error
              [
                finding "page.missing" file "The page has no page.html."
                  "Add page.html, the page's template.";
              ]
        | Some src -> (
            match Lfm_tmpl.Parser.parse ~file src with
            | Error d -> Error [ d ]
            | Ok t -> (
                match Lfm_tmpl.Structure.build t with
                | Error d -> Error [ d ]
                | Ok nodes -> (
                    let env =
                      {
                        Lfm_tmpl.Render.globals = [ ("page", page_value p cfg); ("site", site) ];
                        components = comps;
                        site;
                      }
                    in
                    match Lfm_tmpl.Render.render env ~file nodes with
                    | Ok html -> Ok { path = out_path cfg p; bytes = Lfm_tmpl.Html.to_string html }
                    | Error d -> Error [ d ]))))
      loaded
  in
  let findings =
    comp_errs @ cfg_errs @ List.concat_map (function Error ds -> ds | Ok _ -> []) results
  in
  { pages = List.length pages; outputs = List.filter_map Result.to_option results; findings }
