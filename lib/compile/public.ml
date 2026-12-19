(* Fixed-URL files (6.2): public/ in a page and _public/ at a site's root ship verbatim to that folder of
   the output — the one exception to "only what is referenced ships". A file there replaces the
   default lfm generates at the same URL (robots.txt, sitemap.xml, favicon.ico); any other collision is
   an error. *)
open Lfm_base

let replaceable = [ "robots.txt"; "sitemap.xml"; "favicon.ico" ]

(* Files the operating system leaves behind, never meant to ship. *)
let junk n = n = ".DS_Store" || n = "Thumbs.db" || n = "desktop.ini"
let ships name = not (junk name || Fs.temporary name)
let finding rule file message fix = Rule.at rule file message ~fix

(* Every file under [dir], as (path relative to it, absolute path), dot-folders like .well-known
   included, symlinked folders followed while they stay inside the site: one that leads out is
   listed itself, reported once, never walked. *)
let folders = Stage.create ()

let files ~real_root dir =
  Stage.get folders dir real_root @@ fun () ->
  let inside r =
    match Fs.realpath (Filename.concat dir r) with
    | real -> Fs.is_under ~dir:real_root real
    | exception Unix.Unix_error _ -> false
  in
  Fs.files_under ~follow:true ~enter:inside dir
  |> List.filter (fun r -> ships (Filename.basename r))
  |> List.map (fun r -> (r, Filename.concat dir r))

(* [folders]: (source folder, output prefix) pairs, e.g. ("site/_public", "") and
   ("site/about/public", "about/"). [root]: nothing may lead outside it through a symlink. *)
(* The files of a folder outside the site (a mount): symlinks may not lead out of the folder. *)
let listing dir = files ~real_root:(try Fs.realpath dir with Unix.Unix_error _ -> dir) dir

let collect ~root ~folders (outputs : Output.t list) =
  let real_root = try Fs.realpath root with Unix.Unix_error _ -> root in
  (* A folder outside the site (a mount the config names) keeps its symlinks inside itself. *)
  let root_of dir =
    match Fs.realpath dir with
    | real when Fs.is_under ~dir:real_root real -> real_root
    | real -> real
    | exception Unix.Unix_error _ -> real_root
  in
  (* Paths compare without case: on a case-insensitive file system (macOS, Windows) Robots.txt and
     robots.txt are one file, and which one survives would depend on the order of the writes. *)
  let key = String.lowercase_ascii in
  let taken = Hashtbl.create 64 in
  List.iter (fun (o : Output.t) -> Hashtbl.replace taken (key o.path) o.path) outputs;
  let seen = Hashtbl.create 16 in
  let findings = ref [] and add = ref [] and replaced = Hashtbl.create 4 in
  List.iter
    (fun (dir, prefix) ->
      List.iter
        (fun (rel, full) ->
          let path = prefix ^ rel in
          let shown = Filename.concat (Filename.basename dir) rel in
          match Fs.realpath full with
          | real when not (Fs.is_under ~dir:(root_of dir) real) ->
              findings :=
                finding Compile_rules.public_outside full
                  (Printf.sprintf "%s is a symlink to %s, outside the site." shown real)
                  "Copy the file in instead of linking to it."
                :: !findings
          | _ when String.starts_with ~prefix:(Output.assets ^ "/") (key path) ->
              (* lfm names everything there by its content: a file kept under the same name would
                 never be replaced when it changes. *)
              findings :=
                finding Compile_rules.public_collision full
                  (Printf.sprintf "%s ships into _assets/, the folder lfm names by content." shown)
                  "Move it out of _assets/: any other folder ships as it is."
                :: !findings
          | _ | (exception Unix.Unix_error _) -> (
              match Hashtbl.find_opt seen (key path) with
              | Some first ->
                  findings :=
                    finding Compile_rules.public_collision full
                      (Printf.sprintf
                         "%s ships to /%s, like %s (names that differ only in case are one file on \
                          many systems)."
                         shown path first)
                      "Keep one of the two files."
                    :: !findings
              | None -> (
                  Hashtbl.replace seen (key path) shown;
                  match Hashtbl.find_opt taken (key path) with
                  | Some generated ->
                      if generated = path && List.mem path replaceable then (
                        Hashtbl.replace replaced path ();
                        add := { Output.path; body = Copy (Output.file full) } :: !add)
                      else
                        findings :=
                          finding Compile_rules.public_collision full
                            (Printf.sprintf "%s would replace /%s, which lfm generates." shown
                               generated)
                            "Rename or remove the file; only robots.txt, sitemap.xml and \
                             favicon.ico may be replaced, under exactly those names."
                          :: !findings
                  | None -> add := { Output.path; body = Copy (Output.file full) } :: !add)))
        (files ~real_root:(root_of dir) dir))
    folders;
  let outputs = List.filter (fun (o : Output.t) -> not (Hashtbl.mem replaced o.path)) outputs in
  (outputs @ List.rev !add, List.rev !findings)

let%test "public files ship; defaults are replaced; other collisions are errors" =
  Lfm_testkit.with_temp_dir "lfm-public" @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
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
  let paths = List.map (fun (o : Output.t) -> o.path) outs in
  paths = [ "index.html"; ".well-known/security.txt"; "robots.txt"; "about/ads.txt" ]
  && (match List.find (fun (o : Output.t) -> o.path = "robots.txt") outs with
    | { body = Copy _; _ } -> true
    | _ -> false)
  && List.map (fun (d : Diagnostic.t) -> d.rule) ds = [ Rule.id Compile_rules.public_collision ]

let%test "a name that differs only in case collides" =
  Lfm_testkit.with_temp_dir "lfm-public" @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "_public/Robots.txt" "x";
  w "_public/about/x.txt" "x";
  w "about/public/X.txt" "x";
  let _, ds =
    collect ~root
      ~folders:
        [ (Filename.concat root "_public", ""); (Filename.concat root "about/public", "about/") ]
      [ { Output.path = "robots.txt"; body = Bytes "gen" } ]
  in
  List.length ds = 2

let%test "public files may not ship into _assets/" =
  Lfm_testkit.with_temp_dir "lfm-public" @@ fun root ->
  Fs.write_atomic (Filename.concat root "_public/_assets/x.txt") "x";
  let outs, ds = collect ~root ~folders:[ (Filename.concat root "_public", "") ] [] in
  outs = [] && List.length ds = 1

let%test "a symlinked folder leading outside the site is reported once, never walked" =
  Lfm_testkit.with_temp_dir "lfm-public" @@ fun d ->
  let root = Filename.concat d "site" and outside = Filename.concat d "elsewhere" in
  List.iter
    (fun n -> Fs.write_atomic (Filename.concat outside n) n)
    [ "a.txt"; "b.txt"; "deep/c.txt" ];
  Fs.write_atomic (Filename.concat root "_public/ok.txt") "ok";
  Unix.symlink outside (Filename.concat root "_public/x");
  let outs, ds = collect ~root ~folders:[ (Filename.concat root "_public", "") ] [] in
  List.map (fun (o : Output.t) -> o.path) outs = [ "ok.txt" ] && List.length ds = 1
