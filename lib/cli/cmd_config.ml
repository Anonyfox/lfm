open Lfm_base
module T = Lfm_tty.Tty
open Output

(* lfm config <page> [key]: the effective config, each value with the file and line it comes from. *)
let run ~json (p : Args.parsed) =
  (* The spec requires the page, so the parser never hands over none; a key may follow. *)
  let dir, key =
    match p.positionals with
    | d :: k :: _ -> (d, Some k)
    | [ d ] -> (d, None)
    | [] -> invalid_arg "config: the parser lets no call without its page through"
  in
  let fail findings next = print_report ~json ~strict:false (failed "config" findings next) in
  (* A key is dotted parts, none of them empty: "", ".url" and "a." name nothing. *)
  let malformed =
    Option.fold ~none:false ~some:(fun k -> k = "" || List.mem "" (String.split_on_char '.' k)) key
  in
  if malformed then
    print_report ~json ~strict:false
      (Report.make "config"
         ~findings:
           [
             Rule.report Cli_rules.usage
               (Printf.sprintf "%s is not a key." (Text.quote (Option.value ~default:"" key)))
               ~fix:"Name a key by its dotted path, such as offers.main.price.";
           ]
         ~next:"run lfm config <page> to see every key")
  else
    match Lfm_site.Discover.discover Lfm_compile.Project.fs dir with
    | Error ds -> fail ds "fix the folders above, then run lfm config again"
    | Ok project -> (
        let page =
          match project with
          | Standalone pg -> Some pg
          (* A page's own folder: a group holding one page is not that page. *)
          | Site { pages; scope = [ path ]; _ } ->
              List.find_opt
                (fun (pg : Lfm_site.Discover.page) -> pg.path = path && pg.dir = Fs.absolute dir)
                pages
          | Site _ -> None
        in
        match page with
        | None ->
            fail
              [
                Rule.report Cli_rules.usage (dir ^ " is not one page.")
                  ~fix:"Name a page folder: lfm config <page>.";
              ]
              "run lfm config with a page folder"
        | Some pg -> (
            match Lfm_compile.Project.config project pg with
            | Error ds -> fail ds "fix the config above, then run lfm config again"
            | Ok cfg -> (
                (* One resolution for both outputs: the key's value, and its leaves under the key. *)
                let shown =
                  match key with
                  | None -> Ok cfg
                  | Some k -> (
                      match Lfm_site.Config.find cfg k with None -> Error k | Some v -> Ok v)
                in
                let leaves =
                  Result.map
                    (fun v ->
                      match key with
                      | None -> Lfm_site.Config.flatten v
                      | Some k ->
                          List.map
                            (fun (path, x) -> ((if path = "" then k else k ^ "." ^ path), x))
                            (Lfm_site.Config.flatten v))
                    shown
                in
                let default =
                  Option.bind key (fun k ->
                      List.find_map
                        (fun (d : Lfm_site.Schema.key) ->
                          if d.name = k then Option.map (fun v -> (d, v)) d.default else None)
                        Lfm_site.Schema.keys)
                in
                match (leaves, default) with
                | Error k, Some ((d : Lfm_site.Schema.key), v) ->
                    (* Left out: lfm's default, said to be one. *)
                    print_report ~json ~strict:false
                      ~body:(fun caps ->
                        Printf.sprintf "  %s\n\n  %s  %s  %s\n" d.doc k (Json.to_string v)
                          (T.styled caps T.Dim "default: the config leaves it out"))
                      (Report.make "config" ~headline:("config of " ^ pg.path)
                         ~data:
                           [
                             ("page", `String pg.path);
                             ("config", v);
                             ("default", `Bool true);
                             ("doc", `String d.doc);
                           ]
                         ~next:
                           (Printf.sprintf "set %s in lfm.json to change it, then run lfm compile" k))
                | Error k, None when Lfm_site.Schema.describe k <> None ->
                    (* A key lfm knows, not set yet: what it takes, so the agent can write it. *)
                    let doc, fields = Option.get (Lfm_site.Schema.describe k) in
                    let w =
                      List.fold_left
                        (fun m (f, _) -> max m (String.length k + 1 + String.length f))
                        0 fields
                    in
                    print_report ~json ~strict:false
                      ~body:(fun caps ->
                        Printf.sprintf "  %s\n\n  %s  %s\n%s" doc k (T.styled caps T.Dim "not set")
                          (String.concat ""
                             (List.map
                                (fun (f, s) ->
                                  if f = "" then Printf.sprintf "    %s\n" s
                                  else Printf.sprintf "    %-*s  %s\n" w (k ^ "." ^ f) s)
                                fields)))
                      (Report.make "config" ~headline:("config of " ^ pg.path)
                         ~data:
                           [
                             ("page", `String pg.path);
                             ("set", `Bool false);
                             ("doc", `String doc);
                             ("takes", `Assoc (List.map (fun (f, s) -> (f, `String s)) fields));
                           ]
                         ~next:(Printf.sprintf "set %s in lfm.json, then run lfm compile" k))
                | Error k, None ->
                    fail
                      [
                        Rule.report Cli_rules.unknown_key
                          (Printf.sprintf "%s has no key %s." pg.path k)
                          ~fix:("Run lfm config " ^ dir ^ " to see every key.");
                      ]
                      "run lfm config without a key"
                | Ok leaves, _ ->
                    (* Origins relative to the site's root (or the page), as an agent would type them. *)
                    let base =
                      match project with Site { root; _ } -> root | Standalone pg -> pg.dir
                    in
                    let where (o : Lfm_site.Config.origin) =
                      Lfm_base.Human.where ~root:base ~line:o.span.start.line o.file
                    in
                    let body caps =
                      let w = List.fold_left (fun m (k, _) -> max m (String.length k)) 0 leaves in
                      String.concat ""
                        (List.map
                           (fun (k, (v : Lfm_site.Config.t)) ->
                             Printf.sprintf "  %-*s  %s  %s\n" w (Render.printable k)
                               (Render.printable (Json.to_string (Lfm_site.Config.to_json v)))
                               (T.styled caps T.Dim (Render.printable (where v.origin))))
                           leaves)
                    in
                    (* With a key: its documentation, and only its part of the config, in both forms. *)
                    let doc =
                      Option.bind key (fun k ->
                          let top =
                            match String.index_opt k '.' with
                            | Some i -> String.sub k 0 i
                            | None -> k
                          in
                          List.find_opt
                            (fun (d : Lfm_site.Schema.key) -> d.name = top)
                            Lfm_site.Schema.keys)
                    in
                    let shown = Result.to_option shown in
                    let body caps =
                      Option.fold ~none:""
                        ~some:(fun (d : Lfm_site.Schema.key) -> "  " ^ d.doc ^ "\n\n")
                        doc
                      ^ body caps
                    in
                    print_report ~body ~json ~strict:false
                      (Report.make "config" ~headline:("config of " ^ pg.path)
                         ~data:
                           ([
                              ("page", `String pg.path);
                              ("config", Option.fold ~none:`Null ~some:Lfm_site.Config.to_json shown);
                              ( "origins",
                                `Assoc
                                  (List.map
                                     (fun (k, (v : Lfm_site.Config.t)) ->
                                       (k, `String (where v.origin)))
                                     leaves) );
                            ]
                           @ Option.fold ~none:[]
                               ~some:(fun (d : Lfm_site.Schema.key) -> [ ("doc", `String d.doc) ])
                               doc)
                         ~next:"change a value in the file named beside it, then run lfm compile")))
        )
