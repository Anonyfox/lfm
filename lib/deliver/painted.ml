open Lfm_base

(* Listing images by the digest of everything that makes them: in this process's memory, and in
   the project's .lfm/listing folder when compile names one, so a new process paints only what
   changed (design 6.6: expensive images are cached in .lfm/). *)

let memo : (string, string) Hashtbl.t = Hashtbl.create 64
let lock = Mutex.create ()
let painted_n = Atomic.make 0

let remember k jpeg =
  Mutex.protect lock (fun () ->
      if Hashtbl.length memo >= 512 then Hashtbl.reset memo;
      Hashtbl.replace memo k jpeg)

let file k = Stage.cache_file (k ^ ".jpg")

let find k =
  (* Retain the file even when memory answers, before consulting either cache. *)
  let path = file k in
  match Mutex.protect lock (fun () -> Hashtbl.find_opt memo k) with
  | Some _ as j -> j
  | None ->
      let jpeg = Option.bind path Fs.read in
      Option.iter (remember k) jpeg;
      jpeg

let store k jpeg =
  remember k jpeg;
  Option.iter
    (fun p -> try Fs.write_atomic p jpeg with Sys_error _ | Unix.Unix_error _ -> ())
    (file k)

let key parts = Digest.to_hex (Digest.string (String.concat "\x00" parts))

let cached k make =
  match find k with
  | Some j -> Ok j
  | None ->
      Result.map
        (fun j ->
          store k j;
          j)
        (make ())

let paint ?limit ~files ~base ~width ~height ~scale jobs =
  let digests =
    List.map (fun (f : Lfm_native.Style.file) -> f.url ^ "=" ^ Digest.string f.data) files
    |> List.sort compare
  in
  let keyed =
    List.map
      (fun (name, html) ->
        ( name,
          html,
          key
            ([
               html;
               base;
               Lfm_native.Image.encoder ();
               string_of_int width;
               string_of_int height;
               Printf.sprintf "%g" scale;
               (match limit with Some l -> string_of_int l | None -> "");
             ]
            @ digests) ))
      jobs
  in
  let missing = List.filter (fun (_, _, k) -> find k = None) keyed in
  let fresh =
    if missing = [] then Ok ()
    else
      match
        Lfm_native.Paint.frames
          ~options:
            {
              Lfm_native.Paint.default with
              frames = false;
              full = true;
              scale;
              scripts = false;
              format = `Jpeg;
              limit = Option.value limit ~default:Lfm_native.Paint.default.limit;
            }
          ~files
          (List.map
             (fun (_, html, k) -> (k, { Lfm_native.Paint.html; base; width; height }))
             missing)
      with
      | Error e -> Error e
      | Ok painted -> (
          match
            List.find_map
              (fun (_, r) -> Result.fold ~ok:(fun _ -> None) ~error:Option.some r)
              painted
          with
          | Some e -> Error e
          | None ->
              List.iter
                (fun (k, r) ->
                  match r with
                  | Ok (fr : Lfm_native.Paint.frames) ->
                      Option.iter
                        (fun (full : Lfm_native.Paint.full) ->
                          Atomic.incr painted_n;
                          store k full.image)
                        fr.full
                  | Error _ -> ())
                painted;
              Ok ())
  in
  Result.bind fresh (fun () ->
      let found = List.map (fun (name, _, k) -> (name, find k)) keyed in
      match List.find_opt (fun (_, j) -> j = None) found with
      | Some (name, _) -> Error (name ^ " was not painted")
      | None -> Ok (List.map (fun (name, j) -> (name, Option.get j)) found))

let painted () = Atomic.get painted_n

(* Only lfm's regular, digest-named JPEGs present at the start are candidates.
   Never follow a redirected cache or sweep a replacement folder. *)
let identity kind path =
  match Unix.lstat path with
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
        (try Array.to_list (Sys.readdir dir) with Sys_error _ -> [])
        |> List.filter_map (fun name ->
            if not (owned name) then None
            else Option.map (fun id -> (name, id)) (identity Unix.S_REG (Filename.concat dir name)))
  in
  let value, names = Stage.with_cache dir make in
  let keep = Hashtbl.create 64 in
  List.iter (fun name -> Hashtbl.replace keep name ()) names;
  let candidates = List.filter (fun (name, _) -> not (Hashtbl.mem keep name)) files in
  (value, { dir; before; candidates })

let sweep { dir; before; candidates } =
  if before <> None && directory dir = before then
    List.iter
      (fun (name, id) ->
        let path = Filename.concat dir name in
        if identity Unix.S_REG path = Some id then try Sys.remove path with Sys_error _ -> ())
      candidates

let forget () = Mutex.protect lock (fun () -> Hashtbl.reset memo)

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
            Mutex.protect lock (fun () -> Hashtbl.reset memo);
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

type image = { name : string; jpeg : string }

module Frame = struct
  let width = 1500
  let height = 1125
  let scale = 2.
  let max_images = 20
  let base = "https://lfm.invalid/"

  let tick =
    {|<svg class="tick" viewBox="0 0 24 24" width="26" height="26"><path d="M4 12.5l5 5L20 6.5" fill="none" stroke="#1F7A4D" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"/></svg>|}

  let headline ~avg name =
    let chars = float_of_int (max 1 (Lfm_base.Utf8.length name)) in
    let size = Float.max 56. (Float.min 88. (1380. /. (avg *. chars))) in
    let lines = Float.max 1. (Float.ceil ((size *. avg *. chars /. 1380.) -. 1e-6)) in
    (int_of_float size, int_of_float (Float.ceil (lines *. size *. 1.12)))

  let page_url jpeg = "pages/" ^ Digest.to_hex (Digest.string jpeg) ^ ".jpg"
end

let listing ?(base = Frame.base) ~files pages =
  Result.map
    (List.map (fun (name, jpeg) -> { name; jpeg }))
    (paint ~limit:Shops.image_bytes ~files ~base ~width:Frame.width ~height:Frame.height
       ~scale:Frame.scale pages)

let%test "listing generations retain nested stage hits and worker files across root switches" =
  Lfm_testkit.with_temp_dir "lfm-generations" @@ fun root ->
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
