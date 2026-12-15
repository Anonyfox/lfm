open Lfm_base

(* Only lfm's regular, digest-named JPEGs present at the start are candidates.
   Never follow a redirected cache or sweep a replacement folder. *)
let identity kind path =
  match Fs.lstat path with
  | s when s.st_kind = kind -> Some (s.st_dev, s.st_ino)
  | _ | (exception Unix.Unix_error _) -> None

let directory dir =
  Option.bind (identity Unix.S_DIR (Filename.dirname dir)) (fun _ -> identity Unix.S_DIR dir)

let owned name =
  String.length name = 36
  && Filename.check_suffix name ".jpg"
  && String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) (String.sub name 0 32)

type generation = {
  dir : string;
  before : (int * int) option;
  candidates : (string * (int * int)) list;
}

let at dir make =
  let before = directory dir in
  let files =
    match before with
    | None -> []
    | Some _ ->
        Fs.observing_with None (fun () -> Fs.entries dir)
        |> List.filter_map (fun name ->
            if not (owned name) then None
            else Option.map (fun id -> (name, id)) (identity Unix.S_REG (Filename.concat dir name)))
  in
  let load name = Fs.read (Filename.concat dir name) in
  let store name bytes =
    let path = Filename.concat dir name in
    try Fs.write_atomic path bytes with Sys_error _ | Unix.Unix_error _ -> ()
  in
  let value, names = Stage.with_cache ~load ~store make in
  let keep = Hashtbl.create 64 in
  List.iter (fun name -> Hashtbl.replace keep name ()) names;
  let candidates = List.filter (fun (name, _) -> not (Hashtbl.mem keep name)) files in
  (value, { dir; before; candidates })

let sweep { dir; before; candidates } =
  if before <> None && directory dir = before then
    List.iter
      (fun (name, id) ->
        let path = Filename.concat dir name in
        if identity Unix.S_REG path = Some id then try Fs.unlink path with Sys_error _ -> ())
      candidates

let%fixture key = Lfm_deliver.Painted.key
let%fixture cached k f = Lfm_deliver.Painted.cached k f
let%fixture forget = Lfm_deliver.Painted.forget

let%test "an image is kept by its content, in memory and in the folder, and swept when unused" =
  Lfm_testkit.with_temp_dir "painted" (fun dir ->
      forget ();
      let calls = ref 0 in
      let make () =
        incr calls;
        Ok "jpeg"
      in
      let k = key [ "html" ] in
      let (a, b, c), _ =
        at dir (fun () ->
            let a = cached k make and b = cached k make in
            forget ();
            let c = cached k make in
            (a, b, c))
      in
      (* A new process on the same folder that uses another image sweeps this one. *)
      forget ();
      let _, generation = at dir (fun () -> cached (key [ "other" ]) make) in
      sweep generation;
      let gone = not (Sys.file_exists (Filename.concat dir (k ^ ".jpg"))) in
      forget ();
      a = Ok "jpeg" && b = a && c = a && !calls = 2 && gone)

let%test "listing generations retain nested stage hits and worker files across root switches" =
  Fs.with_temp_tree "lfm-generations" @@ fun root ->
  forget ();
  let a = Filename.concat root "a" and b = Filename.concat root "b" in
  let product = Stage.create () and bundle = Stage.create () in
  let builds = ref 0 and bundles = ref 0 in
  let use name = ignore (cached (key [ name ]) (fun () -> Ok name)) in
  let present dir name = Fs.read (Filename.concat dir (key [ name ] ^ ".jpg")) = Some name in
  let compile scope version =
    Stage.run ~scope ~ambient:(Digest.string "same") @@ fun () ->
    Stage.get_with_files bundle "bundle" version @@ fun () ->
    incr bundles;
    Stage.get_with_files product "product" () (fun () ->
        incr builds;
        let worker = Stage.worker () in
        let job = Domain.spawn (fun () -> worker (fun () -> use "worker")) in
        use "product";
        Domain.join job);
    use version
  in
  let full dir version =
    let (), gen = at dir (fun () -> compile dir version) in
    sweep gen
  in
  (* Warm memory and disk first. Neither a memory hit nor a nested stage hit
     needs a file read from which a sweep could infer liveness. *)
  ignore (at a (fun () -> List.iter use [ "worker"; "product"; "one" ]));
  compile a "one";
  full a "one";
  full b "other";
  full a "one";
  let hits =
    !builds = 2 && !bundles = 2 && present a "one" && present a "worker" && present a "product"
  in
  (* The outer hits let the inner memo expire. Changing the bundle rebuilds
     both stages once. The next edit hits the product inside a fresh bundle. *)
  ignore (at a (fun () -> use "two"));
  full a "two";
  let changed = !builds = 3 && !bundles = 3 && present a "two" && not (present a "one") in
  ignore (at a (fun () -> use "three"));
  full a "three";
  let inner = !builds = 3 && !bundles = 4 && not (present a "two") in
  full a "three";
  let ok =
    hits && changed && inner && !bundles = 4 && present a "worker" && present a "product"
    && present a "three" && present b "other"
  in
  forget ();
  ok

let%test "listing churn stays bounded, aborted builds and replacement paths stay intact" =
  Lfm_testkit.with_temp_dir "lfm-listing" @@ fun root ->
  forget ();
  let dir = Filename.concat root "listing" in
  let file name = Filename.concat dir (key [ name ] ^ ".jpg") in
  let use name = ignore (cached (key [ name ]) (fun () -> Ok name)) in
  let full name =
    let (), gen = at dir (fun () -> use name) in
    sweep gen
  in
  for i = 1 to 12 do
    full (string_of_int i)
  done;
  let bounded = Array.length (Sys.readdir dir) = 1 && Fs.read (file "12") = Some "12" in
  let aborted =
    match
      at dir (fun () ->
          use "cancelled";
          raise Exit)
    with
    | exception Exit -> true
    | _ -> false
  in
  let kept = Fs.read (file "12") = Some "12" in
  let other = Filename.concat dir "author.jpg" in
  Fs.write_atomic other "untouched";
  Unix.symlink other (file "link");
  let (), gen = at dir (fun () -> Fs.write_atomic (file "12") "replacement") in
  sweep gen;
  let intact =
    Fs.read (file "12") = Some "replacement"
    && (not (Sys.file_exists (file "cancelled")))
    && Fs.read (file "link") = Some "untouched"
  in
  let (), gen = at dir ignore in
  Unix.rename dir (dir ^ ".saved");
  Unix.symlink (dir ^ ".saved") dir;
  sweep gen;
  let (), redirected = at dir ignore in
  sweep redirected;
  forget ();
  bounded && aborted && kept && intact && Fs.read (file "12") = Some "replacement"
