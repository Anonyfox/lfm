(* mounts (section 6.2): paths of the host that lfm does not build. A folder mount ships a folder
   there as it is, its pages link targets and sitemap entries; a route mount is answered by another
   server, links under it are accepted, and its sitemap joins robots.txt. *)
open Lfm_base
module Config = Lfm_site.Config

type t = {
  path : string;  (** ["/docs/"] *)
  folder : string option;  (** Absolute. *)
  sitemap : string option;
  at : Diagnostic.location;
  folder_at : Diagnostic.location option;
}

let of_config (c : Config.t option) =
  match Option.bind c (fun c -> Config.get c [ Lfm_site.Schema.Key.mounts ]) with
  | Some { value = Object members; _ } ->
      List.filter_map
        (fun (path, (m : Config.member)) ->
          match m.v.value with
          | Object fields ->
              let str k =
                match List.assoc_opt k fields with
                | Some { v = { value = String s; origin }; _ } -> Some (s, origin)
                | _ -> None
              in
              let folder =
                Option.map
                  (fun (f, (o : Config.origin)) ->
                    let f =
                      if Filename.is_relative f then Filename.concat (Filename.dirname o.file) f
                      else f
                    in
                    (Fs.absolute f, Config.location o))
                  (str "folder")
              in
              Some
                {
                  path;
                  folder = Option.map fst folder;
                  folder_at = Option.map snd folder;
                  sitemap = Option.map fst (str "sitemap");
                  at = Config.location m.key_origin;
                }
          | _ -> None)
        members
  | _ -> []

let invalid ~at message fix = Rule.report Base_rules.config_invalid ~at message ~fix

(* A page lfm builds under a mount, a folder that is not one, a sitemap beside a folder. *)
let check ~pages mounts =
  List.concat_map
    (fun m ->
      let key = "mounts." ^ m.path in
      List.filter_map
        (fun p ->
          let p = if String.ends_with ~suffix:"/" p then p else p ^ "/" in
          if String.starts_with ~prefix:m.path p then
            Some
              (invalid ~at:m.at
                 (Printf.sprintf "%s is a page lfm builds, inside the mount %s." p m.path)
                 "Mount another path, or move the page out of it.")
          else None)
        pages
      @ (match (m.folder, m.folder_at) with
        | Some f, Some at when not (Sys.file_exists f && Sys.is_directory f) ->
            [
              invalid ~at
                (Printf.sprintf "%s.folder names %s, which is no folder." key f)
                "Point it at the folder that holds the built files, relative to this config.";
            ]
        | _ -> [])
      @
      match (m.folder, m.sitemap) with
      | Some _, Some _ ->
          [
            invalid ~at:m.at
              (Printf.sprintf "%s has a folder and a sitemap." key)
              "Remove sitemap: a mounted folder's pages are in lfm's sitemap. sitemap is for a \
               route another server answers.";
          ]
      | None, Some s
        when not (String.starts_with ~prefix:"/" s || String.starts_with ~prefix:"https://" s) ->
          [
            invalid ~at:m.at
              (Printf.sprintf "%s.sitemap is %s, not a path or an https URL." key (Text.quote s))
              "Write it like /app/sitemap.xml.";
          ]
      | _ -> [])
    mounts

let folders mounts =
  List.filter_map
    (fun m ->
      Option.map
        (fun f -> (f, String.sub m.path 1 (String.length m.path - 1)))
        (Option.bind m.folder (fun f ->
             if Sys.file_exists f && Sys.is_directory f then Some f else None)))
    mounts

let is_page f =
  let e = String.lowercase_ascii (Filename.extension f) in
  e = ".html" || e = ".htm"

(* A file's path in the folder as its address: guide/index.html is guide/, a.html stays. *)
let address rel =
  if rel = "index.html" then ""
  else if String.ends_with ~suffix:"/index.html" rel then
    String.sub rel 0 (String.length rel - String.length "index.html")
  else rel

(* Whether a site path (below the base path) under a mount leads somewhere: [None] when no mount
   holds it. A route answers everything under it; a folder, its files. *)
let target mounts path =
  List.find_map
    (fun m ->
      let p = if path ^ "/" = m.path then m.path else path in
      if not (String.starts_with ~prefix:m.path p) then None
      else
        match m.folder with
        | None -> Some true
        | Some f ->
            let rel =
              String.sub p (String.length m.path) (String.length p - String.length m.path)
            in
            let file r =
              Sys.file_exists (Filename.concat f r) && not (Sys.is_directory (Filename.concat f r))
            in
            Some
              (if rel = "" || String.ends_with ~suffix:"/" rel then file (rel ^ "index.html")
               else file rel || file (rel ^ "/index.html") || file (rel ^ ".html")))
    mounts

(* The pages of the mounted folders that search engines may index, as site paths. *)
let indexed = Stage.create ()

let pages mounts =
  List.concat_map
    (fun (dir, prefix) ->
      let html = List.filter (fun (r, _) -> is_page r) (Public.listing dir) in
      let stamps = List.map (fun (_, full) -> (full, Fs.stamp full)) html in
      Stage.get indexed dir stamps @@ fun () ->
      let inputs =
        List.filter_map
          (fun (rel, full) ->
            Option.map
              (fun bytes -> (rel, { Lfm_native.Html5.bytes; charset = None }))
              (Fs.read full))
          html
      in
      match Lfm_native.Html5.parse inputs with
      | Error _ -> []
      | Ok docs ->
          List.filter_map
            (fun (rel, r) ->
              match r with
              | Ok (d : Lfm_native.Html5.doc) when not (Links.noindex d.nodes) ->
                  Some ("/" ^ prefix ^ address rel)
              | _ -> None)
            docs)
    (folders mounts)

let sitemaps mounts = List.filter_map (fun m -> m.sitemap) mounts

(* ── Tests ── *)

let%test
    "a mount's links lead to its files or its route; a page inside one, a missing folder and a \
     sitemap beside a folder are errors" =
  Lfm_testkit.with_temp_dir "lfm-mounts" @@ fun dir ->
  Fs.write_atomic (Filename.concat dir "dist/index.html") "<p>";
  Fs.write_atomic (Filename.concat dir "dist/guide/index.html") "<p>";
  Fs.write_atomic (Filename.concat dir "dist/a.html") {|<meta name="robots" content="noindex">|};
  let at = { Diagnostic.file = "lfm-root.json"; at = None } in
  let m path folder sitemap = { path; folder; sitemap; at; folder_at = Some at } in
  let ms =
    [
      m "/docs/" (Some (Filename.concat dir "dist")) None; m "/app/" None (Some "/app/sitemap.xml");
    ]
  in
  target ms "/docs" = Some true
  && target ms "/docs/guide/" = Some true
  && target ms "/docs/a.html" = Some true
  && target ms "/docs/nope/" = Some false
  && target ms "/app/anything/at/all" = Some true
  && target ms "/blog/" = None
  && List.sort compare (pages ms) = [ "/docs/"; "/docs/guide/" ]
  && sitemaps ms = [ "/app/sitemap.xml" ]
  && List.length (check ~pages:[ "/"; "/docs/inner"; "/blog" ] ms) = 1
  && List.length (check ~pages:[] [ m "/x/" (Some (Filename.concat dir "gone")) (Some "/x/s.xml") ])
     = 2
