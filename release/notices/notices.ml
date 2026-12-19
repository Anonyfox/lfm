(* Writes THIRD_PARTY_NOTICES.txt: the licence text of everything built into the lfm binary, grouped
   by text, so the notices travel with every copy (`lfm version --licenses` prints them).

   Run from the repository root with cargo, go and an opam switch at hand, offline:
     dune exec release/notices/notices.exe            rewrite the file
     dune exec release/notices/notices.exe -- --check  exit 1 when it is not current

   What goes in:
   - Rust: every crate the native engine links (normal dependencies of lfm-native, all platforms;
     proc-macro crates and what only they use run at build time and stay out), with each licence
     file at its root, and those of the C sources a -sys crate bundles. A crate that ships no file
     gets its licence's text from another crate that does, under the crate's own authors.
   - Go: esbuild and the modules it uses, and Go's runtime and standard library.
   - OCaml: the findlib closure of the libraries lfm links (the compiler's own as "ocaml"), plus
     release/notices/linux/ for what only the Linux build links (eio_linux, uring, liburing).
   - Data and fonts: release/notices/data.txt.

   The header records a digest of the inputs (the lock files, lfm.opam and this folder);
   Lfm_cli.Cmd_version's test fails when they change and the file was not written again. *)

module Json = Lfm_base.Json

let die fmt =
  Printf.ksprintf
    (fun s ->
      prerr_endline ("notices: " ^ s);
      exit 2)
    fmt

let read path = In_channel.with_open_bin path In_channel.input_all

let run cmd =
  let ic = Unix.open_process_in cmd in
  let out = In_channel.input_all ic in
  match Unix.close_process_in ic with Unix.WEXITED 0 -> out | _ -> die "%s failed" cmd

let member k = function `Assoc l -> List.assoc_opt k l | _ -> None
let str k j = match member k j with Some (`String s) -> s | _ -> ""
let list k j = match member k j with Some (`List l) -> l | _ -> []

(* One licence text, as compared and printed: line ends unified, trailing blanks and blank edges
   dropped. *)
let normal text =
  let lines =
    String.split_on_char '\n' text
    |> List.map (fun l ->
        let l =
          if String.ends_with ~suffix:"\r" l then String.sub l 0 (String.length l - 1) else l
        in
        let n = ref (String.length l) in
        while !n > 0 && (l.[!n - 1] = ' ' || l.[!n - 1] = '\t') do
          decr n
        done;
        String.sub l 0 !n)
  in
  let rec trim = function "" :: r -> trim r | l -> l in
  String.concat "\n" (List.rev (trim (List.rev (trim lines))))

let licence_file name =
  let n = String.lowercase_ascii name in
  List.exists
    (fun p ->
      n = p
      || String.starts_with ~prefix:(p ^ ".") n
      || String.starts_with ~prefix:(p ^ "-") n
      || String.starts_with ~prefix:(p ^ "_") n)
    [ "license"; "licence"; "copying"; "notice"; "copyright"; "unlicense" ]
  && not
       (String.ends_with ~suffix:".rs" n || String.ends_with ~suffix:".h" n
      || String.ends_with ~suffix:".c" n)

let files_in dir =
  match Sys.readdir dir with
  | names ->
      Array.to_list names |> List.sort compare
      |> List.filter (fun n -> licence_file n && not (Sys.is_directory (Filename.concat dir n)))
      |> List.map (fun n -> (n, read (Filename.concat dir n)))
  | exception Sys_error _ -> []

(* Licence files of bundled C sources: up to three folders down, outside tests and examples. *)
let nested dir =
  let rec go rel depth =
    let here = Filename.concat dir rel in
    let subs =
      match Sys.readdir here with
      | a -> Array.to_list a |> List.sort compare
      | exception Sys_error _ -> []
    in
    List.concat_map
      (fun n ->
        let r = if rel = "" then n else Filename.concat rel n in
        let p = Filename.concat dir r in
        if Sys.is_directory p then
          if
            depth < 3
            && not (List.mem n [ "tests"; "test"; "examples"; "docs"; "doc"; "fuzz"; "target" ])
          then go r (depth + 1)
          else []
        else if rel <> "" && licence_file n then [ (r, read p) ]
        else [])
      subs
  in
  go "" 0

type entry = { name : string; version : string; licence : string; texts : (string * string) list }

(* --- Rust ---------------------------------------------------------------------------------- *)

let rust () =
  let meta =
    match
      Json.of_string
        (run
           "cargo metadata --offline --locked --format-version 1 --manifest-path \
            native/rust/Cargo.toml")
    with
    | Ok j -> j
    | Error e -> die "cargo metadata: %s" e
  in
  let packages = Hashtbl.create 512 in
  List.iter (fun p -> Hashtbl.replace packages (str "id" p) p) (list "packages" meta);
  let resolve = Option.value (member "resolve" meta) ~default:`Null in
  let nodes = Hashtbl.create 512 in
  List.iter (fun n -> Hashtbl.replace nodes (str "id" n) n) (list "nodes" resolve);
  let root = str "root" resolve in
  let proc_macro p =
    List.exists
      (fun t -> List.exists (fun k -> k = `String "proc-macro") (list "kind" t))
      (list "targets" p)
  in
  let seen = Hashtbl.create 512 in
  let rec walk id =
    if not (Hashtbl.mem seen id) then begin
      Hashtbl.replace seen id ();
      match Hashtbl.find_opt nodes id with
      | None -> ()
      | Some n ->
          List.iter
            (fun d ->
              let normal_kind =
                List.exists (fun k -> member "kind" k = Some `Null) (list "dep_kinds" d)
              in
              let pkg = str "pkg" d in
              if normal_kind && not (proc_macro (Hashtbl.find packages pkg)) then walk pkg)
            (list "deps" n)
    end
  in
  walk root;
  Hashtbl.remove seen root;
  Hashtbl.fold (fun id () acc -> Hashtbl.find packages id :: acc) seen []
  |> List.map (fun p ->
      let dir = Filename.dirname (str "manifest_path" p) in
      let own = files_in dir in
      let own =
        match member "license_file" p with
        | Some (`String f) when not (List.mem_assoc f own) ->
            own @ [ (f, read (Filename.concat dir f)) ]
        | _ -> own
      in
      let bundled = match member "links" p with Some (`String _) -> nested dir | _ -> [] in
      let authors =
        List.filter_map (function `String a -> Some a | _ -> None) (list "authors" p)
      in
      ( {
          name = str "name" p;
          version = str "version" p;
          licence = str "license" p;
          texts = own @ bundled;
        },
        authors ))
  |> List.sort (fun (a, _) (b, _) -> compare (a.name, a.version) (b.name, b.version))

(* The text of a licence, from any crate that ships it alone; MIT's and BSD's without the first
   crate's copyright lines, which the authors of the crate in question replace. *)
let canonical rust =
  let kinds =
    [
      ("MIT", "Permission is hereby granted, free of charge");
      ("Apache-2.0", "Version 2.0, January 2004");
      ("MPL-2.0", "Mozilla Public License Version 2.0");
    ]
  in
  List.filter_map
    (fun (id, mark) ->
      List.find_map
        (fun ({ texts; _ }, _) ->
          List.find_map
            (fun (_, t) ->
              let t = normal t in
              match Lfm_base.Text.find t mark with
              | Some _ when id = "MIT" -> (
                  match Lfm_base.Text.find t "Permission is hereby granted" with
                  | Some k -> Some (id, String.sub t k (String.length t - k))
                  | None -> None)
              | Some _
                when id <> "MIT" && not (Lfm_base.Text.contains t "Permission is hereby granted") ->
                  Some (id, t)
              | _ -> None)
            texts)
        rust)
    kinds

(* A crate with no licence file: the first licence of its expression lfm has the text of, under its
   authors; 0BSD, CC0 and the Unlicense ask for no notice. *)
let fill canon (e, authors) =
  if e.texts <> [] then e
  else
    let ids =
      String.map (fun c -> if c = '(' || c = ')' || c = '/' then ' ' else c) e.licence
      |> String.split_on_char ' '
      |> List.filter (fun w -> w <> "" && w <> "OR" && w <> "AND" && w <> "WITH")
    in
    let holders =
      if authors = [] then "the " ^ e.name ^ " developers" else String.concat ", " authors
    in
    match List.find_map (fun id -> Option.map (fun t -> (id, t)) (List.assoc_opt id canon)) ids with
    | Some ("MIT", body) ->
        { e with texts = [ ("MIT", "Copyright (c) " ^ holders ^ "\n\n" ^ body) ] }
    | Some (id, body) -> { e with texts = [ (id, "Copyright: " ^ holders ^ "\n\n" ^ body) ] }
    | None when List.exists (fun i -> List.mem i [ "0BSD"; "CC0-1.0"; "Unlicense"; "MIT-0" ]) ids ->
        { e with texts = [ ("", e.licence ^ ": no notice required. Authors: " ^ holders ^ ".") ] }
    | None ->
        die "%s %s ships no licence file and lfm has no text for %s" e.name e.version e.licence

(* --- Go ------------------------------------------------------------------------------------ *)

let go () =
  let goroot = String.trim (run "cd native/go && go env GOROOT") in
  let version = String.trim (run "cd native/go && go env GOVERSION") in
  let mods =
    run "cd native/go && GOFLAGS=-mod=readonly GOPROXY=off go list -m -json all"
    (* A stream of objects: one per module. *)
    |> fun s ->
    let parts = ref [] and depth = ref 0 and start = ref 0 in
    String.iteri
      (fun i c ->
        if c = '{' then (
          if !depth = 0 then start := i;
          incr depth)
        else if c = '}' then (
          decr depth;
          if !depth = 0 then parts := String.sub s !start (i - !start + 1) :: !parts))
      s;
    List.rev_map
      (fun p -> match Json.of_string p with Ok j -> j | Error e -> die "go list: %s" e)
      !parts
  in
  {
    name = "Go runtime and standard library";
    version;
    licence = "BSD-3-Clause";
    texts = files_in goroot;
  }
  :: List.filter_map
       (fun m ->
         if member "Main" m = Some (`Bool true) then None
         else
           let texts = files_in (str "Dir" m) in
           if texts = [] then die "Go module %s has no licence file" (str "Path" m);
           Some { name = str "Path" m; version = str "Version" m; licence = ""; texts })
       mods

(* --- OCaml --------------------------------------------------------------------------------- *)

(* The libraries lfm's own dune files link from outside the repository. *)
let ocaml_roots = [ "eio_main"; "digestif"; "unix"; "threads.posix" ]

let ocaml () =
  let prefix = String.trim (run "opam var prefix") in
  let lib = Filename.concat prefix "lib" in
  let closure =
    run ("ocamlfind query -r -format '%d' " ^ String.concat " " ocaml_roots)
    |> String.split_on_char '\n'
    |> List.filter_map (fun d ->
        if not (String.starts_with ~prefix:(lib ^ "/") d) then None
        else
          let rel =
            String.sub d (String.length lib + 1) (String.length d - String.length lib - 1)
          in
          Some (List.hd (String.split_on_char '/' rel)))
    |> List.sort_uniq compare
  in
  let installed =
    List.filter_map
      (fun pkg ->
        let line =
          String.trim (run ("opam list --installed --columns=version,license: --short " ^ pkg))
        in
        let version, licence =
          match String.index_opt line ' ' with
          | Some i ->
              ( String.sub line 0 i,
                String.trim (String.sub line i (String.length line - i))
                |> String.map (fun c -> if c = '"' then ' ' else c)
                |> String.trim )
          | None -> (line, "")
        in
        (* A "base" package (seq, threads) is a name for part of the compiler: OCaml's own text. *)
        if version = "base" then None
        else
          let texts = files_in (Filename.concat (Filename.concat prefix "doc") pkg) in
          if texts = [] then die "opam package %s has no licence file in its doc folder" pkg;
          Some { name = pkg; version; licence; texts })
      closure
  in
  (* What only the Linux build links, from release/notices/linux/: never twice where installed. *)
  let linux =
    [
      ("eio_linux", "ISC", "eio");
      ("uring", "ISC", "release/notices/linux/uring.txt");
      ("liburing (bundled by uring)", "MIT OR LGPL-2.1", "release/notices/linux/liburing.txt");
    ]
  in
  installed
  @ List.filter_map
      (fun (name, licence, source) ->
        if List.exists (fun e -> e.name = name) installed then None
        else
          let texts =
            if Sys.file_exists source then [ (Filename.basename source, read source) ]
            else (List.find (fun e -> e.name = source) installed).texts
          in
          Some { name = name ^ " (Linux)"; version = ""; licence; texts })
      linux

(* --- Data ---------------------------------------------------------------------------------- *)

let data () =
  read "release/notices/data.txt" |> String.split_on_char '\n'
  |> List.filter (fun l -> String.trim l <> "" && l.[0] <> '#')
  |> List.map (fun l ->
      match List.map String.trim (String.split_on_char '|' l) with
      | [ title; licence; source ] ->
          let text =
            if String.starts_with ~prefix:"text: " source then
              String.sub source 6 (String.length source - 6)
            else read source
          in
          { name = title; version = ""; licence; texts = [ (source, text) ] }
      | _ -> die "release/notices/data.txt: %s" l)

(* --- Writing ------------------------------------------------------------------------------- *)

(* What the notices are written from: the header names them, so a test of the binary can see that
   they changed (Lfm_cli.Cmd_version). *)
let input_files =
  [
    "native/rust/Cargo.lock";
    "native/go/go.mod";
    "native/go/go.sum";
    "lfm.opam";
    "release/notices/notices.ml";
    "release/notices/data.txt";
    "release/notices/linux/uring.txt";
    "release/notices/linux/liburing.txt";
  ]

let inputs () =
  Digestif.SHA256.(to_hex (digestv_string (List.map read input_files)))
  ^ " " ^ String.concat " " input_files

let section b title entries =
  (* Each distinct text once, after the list of what ships it; texts that differ only in white
     space are one, printed as the first crate ships it. *)
  let groups = Hashtbl.create 64 and order = ref [] and shown = Hashtbl.create 64 in
  let key t =
    String.concat " "
      (List.filter (( <> ) "")
         (String.split_on_char ' ' (String.map (function '\n' | '\t' | '\r' -> ' ' | c -> c) t)))
  in
  List.iter
    (fun e ->
      List.iter
        (fun (_, t) ->
          let t = normal t in
          if t <> "" then begin
            let k = key t in
            if not (Hashtbl.mem groups k) then (
              order := k :: !order;
              Hashtbl.replace groups k [];
              Hashtbl.replace shown k t);
            let label =
              e.name
              ^ (if e.version = "" then "" else " " ^ e.version)
              ^ if e.licence = "" then "" else " (" ^ e.licence ^ ")"
            in
            let have = Hashtbl.find groups k in
            if not (List.mem label have) then Hashtbl.replace groups k (have @ [ label ])
          end)
        e.texts)
    entries;
  Printf.bprintf b "\n\n%s\n%s\n" title (String.make (String.length title) '=');
  List.iter
    (fun k ->
      let t = Hashtbl.find shown k in
      Printf.bprintf b "\n%s\n\n%s\n\n%s\n"
        (String.concat "\n" (Hashtbl.find groups k))
        (String.make 72 '-') t;
      Printf.bprintf b "%s\n" (String.make 72 '-'))
    (List.rev !order)

let () =
  let check = Array.length Sys.argv > 1 && Sys.argv.(1) = "--check" in
  if not (Sys.file_exists "lfm.opam") then die "run from the repository root";
  let rust = rust () in
  let canon = canonical rust in
  let rust = List.map (fill canon) rust in
  let b = Buffer.create (1 lsl 20) in
  Printf.bprintf b
    "Third-party notices for lfm\n\n\
     lfm itself is MIT-licensed (LICENSE). The lfm binary also contains the software and data \
     below, under their own licences. Each text follows the list of what ships it, as its authors \
     ship it. Where a licence is a choice (MIT OR Apache-2.0), lfm takes it under the first; the \
     texts of all the files a project ships are kept. lfm's copies of the MPL-2.0 crates it \
     vendors (Stylo and its parts), with lfm's changes, are in native/rust/vendor/ of \
     https://github.com/Anonyfox/lfm.\n\n\
     inputs %s\n"
    (inputs ());
  section b "Rust crates (the native engine and the C libraries they bundle)" rust;
  section b "Go (the esbuild engine)" (go ());
  section b "OCaml" (ocaml ());
  section b "Data and fonts" (data ());
  let text = Buffer.contents b in
  let path = "THIRD_PARTY_NOTICES.txt" in
  if check then (
    if (not (Sys.file_exists path)) || read path <> text then (
      prerr_endline
        "notices: THIRD_PARTY_NOTICES.txt is not current; run dune exec release/notices/notices.exe";
      exit 1))
  else Out_channel.with_open_bin path (fun oc -> Out_channel.output_string oc text)
