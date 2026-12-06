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
    id =
      (fun path ->
        match Unix.stat path with
        | st -> Some (Printf.sprintf "%d:%d" st.st_dev st.st_ino)
        | exception Unix.Unix_error _ -> None);
  }

let read file =
  try Ok (In_channel.with_open_bin file In_channel.input_all) with Sys_error e -> Error e

let load file =
  match read file with
  | Error e ->
      Error
        [
          ({
             rule = Lfm_base.Rule_id.v "config.invalid";
             severity = Lfm_base.Severity.Error;
             location = Some { file; line = 1; column = 1 };
             message = "Cannot read the file: " ^ e;
             fix = "Check that it exists and is readable.";
           }
            : Lfm_base.Diagnostic.t);
        ]
  | Ok src -> (
      match Lfm_base.Json_src.parse ~file src with
      | Error ds -> Error ds
      | Ok ({ value = Object _; _ } as v) -> Ok (Config.of_source ~file v)
      | Ok v ->
          Error
            [
              ({
                 rule = Lfm_base.Rule_id.v "config.invalid";
                 severity = Lfm_base.Severity.Error;
                 location = Some (Lfm_base.Json_src.location ~file v.span);
                 message =
                   Filename.basename file ^ " holds one JSON object, not another kind of value.";
                 fix = "Wrap the settings in { … }; an empty config is {}.";
               }
                : Lfm_base.Diagnostic.t);
            ])

let root_config : Discover.project -> (Config.t option, Lfm_base.Diagnostic.t list) result =
  function
  | Standalone _ -> Ok None
  | Site { root; _ } -> Result.map Option.some (load (Filename.concat root "lfm-root.json"))

let rec config ?root (project : Discover.project) (page : Discover.page) =
  match (root, project) with
  | Some r, Discover.Site _ ->
      Result.map
        (fun p -> Config.merge ~root:r ~page:p)
        (load (Filename.concat page.dir "lfm.json"))
  | _ -> config_uncached project page

and config_uncached (project : Discover.project) (page : Discover.page) =
  let page_cfg = load (Filename.concat page.dir "lfm.json") in
  match project with
  | Standalone _ -> page_cfg
  | Site { root; _ } -> (
      match (load (Filename.concat root "lfm-root.json"), page_cfg) with
      | Ok r, Ok p -> Ok (Config.merge ~root:r ~page:p)
      | Error a, Error b -> Error (a @ b)
      | Error a, _ | _, Error a -> Error a)
