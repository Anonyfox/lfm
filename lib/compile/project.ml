open Lfm_site

let fs : Discover.fs =
  {
    list =
      (fun path ->
        match Sys.readdir path with
        | names ->
            Some
              (Array.to_list names |> List.sort compare
              |> List.map (fun name ->
                  {
                    Discover.name;
                    is_dir =
                      (try Sys.is_directory (Filename.concat path name) with Sys_error _ -> false);
                  }))
        | exception Sys_error _ -> None);
    file =
      (fun path ->
        match Unix.stat path with
        | { st_kind = S_REG; _ } -> true
        | _ | (exception Unix.Unix_error _) -> false);
    id =
      (fun path ->
        match Unix.stat path with
        | st -> Some (Printf.sprintf "%d:%d" st.st_dev st.st_ino)
        | exception Unix.Unix_error _ -> None);
    cwd = Sys.getcwd;
  }

let read file =
  try Ok (In_channel.with_open_bin file In_channel.input_all) with Sys_error e -> Error e

let load ~source file =
  match read file with
  | Error e ->
      Error
        [
          Lfm_base.Rule.at Lfm_base.Base_rules.config_invalid file ("Cannot read the file: " ^ e)
            ~fix:"Check that it exists and is readable.";
        ]
  | Ok src -> (
      match Lfm_base.Json_src.parse ~file src with
      | Error ds -> Error ds
      | Ok ({ value = Object _; _ } as v) -> Ok (Config.of_source ~source ~file v)
      | Ok v ->
          Error
            [
              Lfm_base.Rule.report Lfm_base.Base_rules.config_invalid
                ~at:(Lfm_base.Json_src.location ~file v.span)
                (Filename.basename file ^ " holds one JSON object, not another kind of value.")
                ~fix:"Wrap the settings in { … }; an empty config is {}.";
            ])

let root_config : Discover.project -> (Config.t option, Lfm_base.Diagnostic.t list) result =
  function
  | Standalone _ -> Ok None
  | Site { root; _ } ->
      Result.map Option.some (load ~source:Config.Root (Filename.concat root "lfm-root.json"))

type loaded = { own : Config.t; effective : Config.t }

let page_config ~root (page : Discover.page) =
  Result.map
    (fun own ->
      {
        own;
        effective = (match root with Some r -> Config.merge ~root:r ~page:own | None -> own);
      })
    (load ~source:Config.Page (Filename.concat page.dir "lfm.json"))

let config project page =
  match (root_config project, page_config ~root:None page) with
  | Ok root, Ok l ->
      Ok (match root with Some r -> Config.merge ~root:r ~page:l.own | None -> l.own)
  | Error a, Error b -> Error (a @ b)
  | Error a, Ok _ | Ok _, Error a -> Error a

let%test "a page's config is its own and, in a site, merged over the root's" =
  Lfm_testkit.with_temp_dir "lfm-project" @@ fun d ->
  let w rel s = Lfm_base.Fs.write_atomic (Filename.concat d rel) s in
  w "lfm-root.json" {|{"brand":"B","title":"root"}|};
  w "a/lfm.json" {|{"title":"A"}|};
  w "b/lfm.json" "[1]";
  let page dir = { Discover.path = "/" ^ dir; dir = Filename.concat d dir } in
  match root_config (Discover.Site { root = d; pages = []; scope = []; components = [] }) with
  | Ok (Some root) -> (
      match
        (page_config ~root:(Some root) (page "a"), page_config ~root:(Some root) (page "b"))
      with
      | Ok l, Error _ ->
          Config.get l.effective [ "brand" ] <> None
          && Config.get l.own [ "brand" ] = None
          && (match Config.get l.effective [ "title" ] with
            | Some { value = String "A"; _ } -> true
            | _ -> false)
          && Result.is_error (page_config ~root:None (page "missing"))
      | _ -> false)
  | _ -> false
