open Lfm_base
open Lfm_site

let fs : Discover.fs =
  {
    list =
      (fun path ->
        Option.map
          (fun entries ->
            List.sort compare
              (List.map
                 (fun (e : Lfm_base.Fs.entry) ->
                   { Discover.name = e.name; is_dir = e.kind = Lfm_base.Fs.Dir })
                 (List.filter (fun (e : Fs.entry) -> not (Fs.temporary e.name)) entries)))
          (Lfm_base.Fs.list path));
    file =
      (fun path ->
        match Fs.stat path with
        | { st_kind = S_REG; _ } -> true
        | _ | (exception Unix.Unix_error _) -> false);
    id =
      (fun path -> Option.map (fun (dev, ino) -> Printf.sprintf "%d:%d" dev ino) (Fs.identity path));
    cwd = Sys.getcwd;
  }

let discovered = Stage.create ()
let discover root = Stage.get discovered root () (fun () -> Discover.discover fs root)
let read file = try Ok (Fs.read_exn file) with Sys_error e -> Error e
let configs = Stage.create ()

let load file =
  Stage.get configs file () @@ fun () ->
  match read file with
  | Error e ->
      Error
        [
          Lfm_base.Rule.at Lfm_base.Base_rules.config_invalid file ("Cannot read the file: " ^ e)
            ~fix:"Check that it exists and is readable.";
        ]
  | Ok src -> Config.parse ~file src

(* A profile's overlay of a config file: lfm.json's is lfm.<profile>.json beside it. *)
let overlay_file ~profile file = Filename.remove_extension file ^ "." ^ profile ^ ".json"

(* A config file under a profile: its overlay, when there is one, merged over it as a page's config
   merges over the root's, so the overlay's keys and nulls win and its findings point into it. *)
let with_overlay ?profile file =
  Result.bind (load file) @@ fun base ->
  match profile with
  | None -> Ok base
  | Some profile ->
      let o = overlay_file ~profile file in
      if not (Fs.exists o) then Ok base
      else
        Result.map
          (fun over -> { (Config.merge ~root:base ~page:over) with origin = base.origin })
          (load o)

let root_config ?profile : Discover.project -> (Config.t option, Lfm_base.Diagnostic.t list) result
    = function
  | Standalone _ -> Ok None
  | Site { root; _ } ->
      Result.map Option.some (with_overlay ?profile (Filename.concat root "lfm-root.json"))

type loaded = { own : Config.t; effective : Config.t }

let merged = Stage.create ()

let page_config ?profile ~root (page : Discover.page) =
  Stage.get merged page.dir (root, profile) @@ fun () ->
  Result.map
    (fun own ->
      {
        own;
        effective = (match root with Some r -> Config.merge ~root:r ~page:own | None -> own);
      })
    (with_overlay ?profile (Filename.concat page.dir "lfm.json"))

let has_profile ~profile (project : Discover.project) =
  let exists file = Fs.exists (overlay_file ~profile file) in
  match project with
  | Standalone p -> exists (Filename.concat p.dir "lfm.json")
  | Site { root; pages; _ } ->
      exists (Filename.concat root "lfm-root.json")
      || List.exists (fun (p : Discover.page) -> exists (Filename.concat p.dir "lfm.json")) pages

let config ?profile project page =
  match (root_config ?profile project, page_config ?profile ~root:None page) with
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
  let page dir = { products = []; Discover.path = "/" ^ dir; dir = Filename.concat d dir } in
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

let%test "a profile's overlays merge over the root's and the page's config, nulls removing" =
  Lfm_testkit.with_temp_dir "lfm-project" @@ fun d ->
  let w rel s = Lfm_base.Fs.write_atomic (Filename.concat d rel) s in
  w "lfm-root.json" {|{"brand":"B","offers":{"plan":{"sku":"p","checkout":"https://buy.live/x"}}}|};
  w "lfm-root.preview.json"
    {|{"offers":{"plan":{"checkout":"https://buy.test/x"}},"indexing":false}|};
  w "a/lfm.json" {|{"title":"A","note":"n"}|};
  w "a/lfm.preview.json" {|{"note":null}|};
  let project = Discover.Site { root = d; pages = []; scope = []; components = [] } in
  let page = { products = []; Discover.path = "/a"; dir = Filename.concat d "a" } in
  let str c k =
    match Config.find c k with Some { value = String s; _ } -> s | Some _ -> "?" | None -> "-"
  in
  match (config project page, config ~profile:"preview" project page) with
  | Ok plain, Ok preview ->
      str plain "offers.plan.checkout" = "https://buy.live/x"
      && str preview "offers.plan.checkout" = "https://buy.test/x"
      && str preview "offers.plan.sku" = "p"
      && Config.find preview "indexing" <> None
      && str plain "note" = "n"
      && str preview "note" = "-"
      && has_profile ~profile:"preview" project
      && not (has_profile ~profile:"prevew" project)
  | _ -> false
