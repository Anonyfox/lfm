open Lfm_base

type 'a t = { table : (string, Digest.t * 'a) Hashtbl.t; lock : Mutex.t }

let create () = { table = Hashtbl.create 8; lock = Mutex.create () }

let key ?(also = "") (i : Context.input) =
  let files =
    List.map
      (fun rel ->
        (rel, try Some (Digest.file (Filename.concat i.dir rel)) with Sys_error _ -> None))
      (try Fs.files_under i.dir with _ -> [])
  in
  Digest.string
    (Marshal.to_string
       ( i.dir,
         i.page,
         i.pictured,
         Option.map (fun c -> Json.to_string (Lfm_site.Config.to_json c)) i.config,
         i.config_file,
         i.offers,
         i.offer,
         i.lang,
         i.seller,
         i.copy,
         i.today,
         also,
         files )
       [])

let find_or_make m ?also ~path (i : Context.input) make =
  let k = key ?also i in
  match Mutex.protect m.lock (fun () -> Hashtbl.find_opt m.table i.dir) with
  | Some (k', t) when k' = k && match path t with Some p -> not (i.taken p) | None -> true -> t
  | _ ->
      let t = make () in
      Mutex.protect m.lock (fun () -> Hashtbl.replace m.table i.dir (k, t));
      t

let%test "an unchanged folder answers from memory; a changed file or a taken path makes it again" =
  Lfm_testkit.with_temp_dir "memo" @@ fun root ->
  Fs.write_atomic (Filename.concat root "a.md") "one";
  let m = create () and made = ref 0 in
  let taken = ref false in
  let i = Context.input (Context.v ~taken:(fun _ -> !taken) root) "x" in
  let i = { i with dir = root } in
  let get () =
    find_or_make m
      ~path:(fun _ -> Some "p")
      i
      (fun () ->
        incr made;
        !made)
  in
  let a = get () in
  let b = get () in
  Fs.write_atomic (Filename.concat root "a.md") "two";
  let c = get () in
  taken := true;
  let d = get () in
  a = 1 && b = 1 && c = 2 && d = 3
