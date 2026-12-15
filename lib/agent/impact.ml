open Lfm_base
module D = Lfm_site.Discover

type t = {
  root : string;
  prefix : string;
  dirs : (string, string) Hashtbl.t;
  pages : (string, string) Hashtbl.t;
  inputs : Stage.inputs;
}

let page t file =
  let rec up path =
    match Hashtbl.find_opt t.dirs path with
    | Some _ as p -> p
    | None ->
        let parent = Filename.dirname path in
        if path = t.root || parent = path then None else up parent
  in
  up file

let own t file =
  if
    List.mem (Filename.basename file)
      [ "page.html"; "page.css"; "page.js"; "lfm.json"; "concept.md" ]
  then Hashtbl.find_opt t.dirs (Filename.dirname file)
  else None

let component t file =
  let prefix = t.prefix in
  if String.starts_with ~prefix file then
    let start = String.length prefix in
    let stop = Option.value ~default:(String.length file) (String.index_from_opt file start '/') in
    String.sub file (String.length t.root + 1) (stop - String.length t.root - 1)
  else file

let create ?previous root project trace =
  let inputs = Stage.inputs ?previous:(Option.map (fun t -> t.inputs) previous) trace in
  let t =
    {
      root;
      prefix = Filename.concat root "_shared/";
      dirs = Hashtbl.create 128;
      pages = Hashtbl.create 128;
      inputs;
    }
  in
  let pages =
    match project with Some (D.Site s) -> s.pages | Some (Standalone p) -> [ p ] | None -> []
  in
  List.iter
    (fun (p : D.page) ->
      Hashtbl.replace t.dirs p.dir p.path;
      Hashtbl.replace t.pages p.path p.dir)
    pages;
  t

let changed t = Stage.changed t.inputs
let stamp t file = Stage.stamp t.inputs file
let recorded t file = Stage.consumers t.inputs file <> []

let verified t path =
  match Hashtbl.find_opt t.pages path with
  | None -> false
  | Some dir -> List.mem "verified" (Stage.consumers t.inputs (Filename.concat dir "page.html"))

let reaches t file =
  let seen = Hashtbl.create 8 in
  let rec visit acc path =
    if Hashtbl.mem seen path then acc
    else (
      Hashtbl.add seen path ();
      let acc =
        match Hashtbl.find_opt t.pages path with
        | Some _ -> path :: acc
        | None -> (
            if Filename.is_relative path then acc
            else match page t path with None -> acc | Some p -> p :: acc)
      in
      let next =
        Stage.consumers t.inputs path
        |> List.filter_map (fun name ->
            if name = "" || (name = t.root && not (Hashtbl.mem t.dirs name)) then None
            else Some (component t name))
      in
      List.fold_left visit acc next)
  in
  let extra = if Filename.basename file = "lfm.json" then visit [] "site.pages" else [] in
  if file = Filename.concat t.root "lfm-root.json" then List.of_seq (Hashtbl.to_seq_keys t.pages)
  else List.sort_uniq compare (visit (visit extra (component t file)) file)

let related t (d : Diagnostic.t) =
  let pages = Option.to_list (Option.bind d.location (fun l -> page t l.file)) in
  let more = Stage.related t.inputs d in
  let more =
    match (pages, d.location) with
    | [], Some { file; _ } when String.starts_with ~prefix:t.prefix file -> reaches t file @ more
    | _ -> more
  in
  List.fold_left
    (fun pages name ->
      let name =
        if String.length name > 1 && String.ends_with ~suffix:"/" name then
          String.sub name 0 (String.length name - 1)
        else name
      in
      if List.mem name pages then pages else name :: pages)
    pages more
