(* design.machine's page corpus as the training tool reads it (rewrite/defaults.md 5, corpora); written
   by rewrite/train/pages.ml. Every page is a folder under ~/.cache/lfm-corpus/pages holding
   page.html, page.json and the files the page loads:

     human/<domain>/                  2019 Wayback snapshots of home pages
     generated/<model>/<id>/          single-file pages written by OpenAI models
     generated/codex/<trial>/<page>/  compiled output of the unsupervised Codex trials
     human-d2c/d2c-<n>/               Design2Code's 2019 pages from C4
     production/<site>/<page>/        the owner's production sites (horizon, the shop)

   page.json: {"group", "lang", "kind", "base", "files": [{"url", "file"}], ...}. [base] is the
   page's absolute URL; each file is the absolute URL the page (or a stylesheet) asks for and its
   path relative to the folder, so a painter is given every file under the URL it is asked for. *)
open Lfm_base

type kind = Human | Generated

let kind_name = function Human -> "human" | Generated -> "generated"
let kind_of_name = function "human" -> Some Human | "generated" -> Some Generated | _ -> None

type page = {
  group : string;  (** Held out together: a domain, a model, a Codex trial, horizon. *)
  lang : string;  (** One of the eight, or [""] when unknown. *)
  kind : kind;
  folder : string;  (** Absolute; holds page.html and page.json. *)
}

let root () =
  Filename.concat (Option.value ~default:"." (Sys.getenv_opt "HOME")) ".cache/lfm-corpus/pages"

let str l k = match List.assoc_opt k l with Some (`String s) -> s | _ -> ""

let meta folder =
  match Option.map Json.of_string (Fs.read (Filename.concat folder "page.json")) with
  | Some (Ok (`Assoc l)) -> Some l
  | _ -> None

let list ?(root = root ()) () =
  Fs.files_under root
  |> List.filter (fun rel -> Filename.basename rel = "page.json")
  |> List.filter_map (fun rel ->
      let folder = Filename.concat root (Filename.dirname rel) in
      match meta folder with
      | Some l when Sys.file_exists (Filename.concat folder "page.html") ->
          Option.map
            (fun kind -> { group = str l "group"; lang = str l "lang"; kind; folder })
            (kind_of_name (str l "kind"))
      | _ -> None)

(* The page's base URL and files, (absolute URL, path on disk). *)
let files p =
  match meta p.folder with
  | None -> ("", [])
  | Some l ->
      ( str l "base",
        match List.assoc_opt "files" l with
        | Some (`List fs) ->
            List.filter_map
              (function
                | `Assoc f -> Some (str f "url", Filename.concat p.folder (str f "file"))
                | _ -> None)
              fs
        | _ -> [] )

let sha256 s = Digestif.SHA256.(to_hex (digest_string s))

(* ── Tests ── *)

let%test "a corpus folder lists its pages" =
  let dir = Filename.concat (Filename.get_temp_dir_name ()) "lfm-page-corpus-test" in
  Fs.rm_rf dir;
  let page = Filename.concat dir "human/example.org" in
  Fs.mkdir_p page;
  Fs.write_atomic (Filename.concat page "page.html") "<p>hi";
  Fs.write_atomic
    (Filename.concat page "page.json")
    {|{"group":"example.org","lang":"en","kind":"human","base":"https://example.org/","files":[{"url":"https://example.org/a.css","file":"files/a.css"}]}|};
  let ps = list ~root:dir () in
  let ok =
    match ps with
    | [ p ] ->
        p.group = "example.org" && p.lang = "en" && p.kind = Human
        && files p
           = ( "https://example.org/",
               [ ("https://example.org/a.css", Filename.concat page "files/a.css") ] )
    | _ -> false
  in
  Fs.rm_rf dir;
  ok
