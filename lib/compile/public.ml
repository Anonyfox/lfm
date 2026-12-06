(* Fixed-URL files (6.2): public/ in a page and _public/ at a site's root ship verbatim to that folder of
   the output — the one exception to "only what is referenced ships". A file there replaces the
   default lfm generates at the same URL (robots.txt, sitemap.xml, favicon.ico); any other collision is
   an error. *)
open Lfm_base

let replaceable = [ "robots.txt"; "sitemap.xml"; "favicon.ico" ]

(* Files the operating system leaves behind, never meant to ship. *)
let junk n = n = ".DS_Store" || n = "Thumbs.db" || n = "desktop.ini"

let finding rule file message fix : Diagnostic.t =
  {
    rule = Rule_id.v rule;
    severity = Severity.Error;
    location = Some { file; line = 1; column = 1 };
    message;
    fix;
  }

(* Every file under [dir], as (path relative to it, absolute path), dot-folders like .well-known
   included. *)
let rec files dir rel =
  let here = if rel = "" then dir else Filename.concat dir rel in
  match Sys.readdir here with
  | names ->
      Array.to_list names |> List.sort compare
      |> List.concat_map (fun n ->
          let r = if rel = "" then n else rel ^ "/" ^ n in
          let full = Filename.concat dir r in
          if junk n then [] else if Sys.is_directory full then files dir r else [ (r, full) ])
  | exception Sys_error _ -> []

(* [folders]: (source folder, output prefix) pairs, e.g. ("site/_public", "") and
   ("site/about/public", "about/"). [root]: nothing may lead outside it through a symlink. *)
let collect ~root ~folders (outputs : Output.t list) =
  let real_root = try Unix.realpath root with Unix.Unix_error _ -> root in
  let taken = Hashtbl.create 64 in
  List.iter (fun (o : Output.t) -> Hashtbl.replace taken o.path ()) outputs;
  let seen = Hashtbl.create 16 in
  let findings = ref [] and add = ref [] and replaced = ref [] in
  List.iter
    (fun (dir, prefix) ->
      List.iter
        (fun (rel, full) ->
          let path = prefix ^ rel in
          let shown = Filename.concat (Filename.basename dir) rel in
          match Unix.realpath full with
          | real
            when not
                   (real = real_root
                   || String.length real > String.length real_root
                      && String.sub real 0 (String.length real_root + 1) = real_root ^ "/") ->
              findings :=
                finding "public.outside" full
                  (Printf.sprintf "%s is a symlink to %s, outside the site." shown real)
                  "Copy the file in instead of linking to it."
                :: !findings
          | _ | (exception Unix.Unix_error _) ->
              if Hashtbl.mem seen path then
                findings :=
                  finding "public.collision" full
                    (Printf.sprintf "%s ships to /%s, like %s." shown path (Hashtbl.find seen path))
                    "Keep one of the two files."
                  :: !findings
              else (
                Hashtbl.replace seen path shown;
                if Hashtbl.mem taken path then
                  if List.mem path replaceable then (
                    replaced := path :: !replaced;
                    add := { Output.path; body = Copy full } :: !add)
                  else
                    findings :=
                      finding "public.collision" full
                        (Printf.sprintf "%s would replace /%s, which lfm generates." shown path)
                        "Rename or remove the file; only robots.txt, sitemap.xml and favicon.ico \
                         may be replaced."
                      :: !findings
                else add := { Output.path; body = Copy full } :: !add))
        (files dir ""))
    folders;
  let outputs = List.filter (fun (o : Output.t) -> not (List.mem o.path !replaced)) outputs in
  (outputs @ List.rev !add, List.rev !findings)

let%test "public files ship; defaults are replaced; other collisions are errors" =
  let root =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "lfm-public-%d" (Unix.getpid ()))
  in
  let rec mk d =
    if not (Sys.file_exists d) then (
      mk (Filename.dirname d);
      Sys.mkdir d 0o755)
  in
  let rec rm p =
    if Sys.is_directory p then (
      Array.iter (fun n -> rm (Filename.concat p n)) (Sys.readdir p);
      Sys.rmdir p)
    else Sys.remove p
  in
  let w rel s =
    let f = Filename.concat root rel in
    mk (Filename.dirname f);
    Out_channel.with_open_bin f (fun oc -> output_string oc s)
  in
  w "_public/robots.txt" "User-agent: *";
  w "_public/.well-known/security.txt" "x";
  w "_public/.DS_Store" "x";
  w "_public/index.html" "x";
  w "about/public/ads.txt" "x";
  let outs, ds =
    collect ~root
      ~folders:
        [ (Filename.concat root "_public", ""); (Filename.concat root "about/public", "about/") ]
      [
        { Output.path = "robots.txt"; body = Bytes "gen" };
        { path = "index.html"; body = Bytes "<p>" };
      ]
  in
  rm root;
  let paths = List.map (fun (o : Output.t) -> o.path) outs in
  paths = [ "index.html"; ".well-known/security.txt"; "robots.txt"; "about/ads.txt" ]
  && (match List.find (fun (o : Output.t) -> o.path = "robots.txt") outs with
    | { body = Copy _; _ } -> true
    | _ -> false)
  && List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) ds = [ "public.collision" ]
