open Lfm_base
open Lfm_site

(* Links against the page graph. Orphans are a whole-site question; a targeted run reports only
   its own pages' links. *)
let check_links ~par ~base_url ~slash ~declared ~in_scope ~whole_site ~free ~mounted pages rendered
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
  Links.check ~par ?base:base_url ~slash ~declared ~unread ~free ~mounted link_pages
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
