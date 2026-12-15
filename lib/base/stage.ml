(* A stage owns one result per page. Its ordinary inputs come from the preceding stages; its disk
   inputs are the observations made while computing that result, including on worker domains. *)
type run = {
  scope : string;
  start : float;
  generated : (string, Fs.stamp) Hashtbl.t;
  guard : Mutex.t;
  mutable snapshot : Snapshot.t option;
  ambient : Digest.t;
}

type read = string * Fs.observation * Digest.t option * string option
type ('a, 'b) entry = { ambient : Digest.t; input : 'a; reads : read list; value : 'b }
type ('a, 'b) t = ('a, 'b) entry Memo.t

let current : run option Domain.DLS.key = Domain.DLS.new_key (fun () -> None)
let finishers = ref []

let create () =
  let memo = Memo.create () in
  finishers := (fun scope -> Memo.advance memo ~scope) :: !finishers;
  memo

let advance scope = List.iter (fun finish -> finish scope) !finishers

let forget scope =
  advance scope;
  advance scope

let with_run run f =
  let old = Domain.DLS.get current in
  Domain.DLS.set current run;
  Fun.protect ~finally:(fun () -> Domain.DLS.set current old) f

let worker () =
  let run = Domain.DLS.get current and observer = Fs.observing () in
  fun f -> with_run run (fun () -> Fs.observing_with observer f)

(* The executable's identity is fixed for the lifetime of this process, even if replaced on disk. *)
let build_id =
  let file = Sys.executable_name in
  let identity = match Fs.stamp file with None -> file | Some s -> Fs.stamp_text s in
  Digest.to_hex (Digest.string identity)

let ambient ~date ~options =
  let env =
    Unix.environment () |> Array.to_list
    |> List.filter (String.starts_with ~prefix:"LFM_")
    |> List.sort compare
  in
  Digest.string (Marshal.to_string (build_id, date, env, options, Sys.getcwd ()) [])

let active () = Option.is_some (Domain.DLS.get current)

(* Some native engines open files themselves. For a self-contained deliverable its whole
   source folder is the unit of work, including any fonts or images the engine selects. *)
let sources dir =
  Fs.files_under ~follow:true dir
  |> List.iter (fun rel -> ignore (Fs.stamp (Filename.concat dir rel)))

let run ~scope ~ambient f =
  match Domain.DLS.get current with
  | Some r when r.scope = scope && r.ambient = ambient -> f ()
  | _ ->
      let r =
        {
          scope;
          ambient;
          generated = Hashtbl.create 16;
          guard = Mutex.create ();
          snapshot = None;
          start = Unix.gettimeofday ();
        }
      in
      Fun.protect ~finally:(fun () -> advance scope) (fun () -> with_run (Some r) f)

(* A content-addressed file we just installed atomically is complete before its
   first read. Only that exact stamp qualifies. Replacements remain racy. *)
let produced file stamp =
  Option.iter
    (fun run -> Mutex.protect run.guard (fun () -> Hashtbl.replace run.generated file stamp))
    (Domain.DLS.get current)

let snapshot s = Option.iter (fun r -> r.snapshot <- Some s) (Domain.DLS.get current)
let hash file = try Some (Digest.file file) with Sys_error _ -> None

let valid run (file, event, digest, watched) =
  match (run.snapshot, watched) with
  | Some t, Some key when Snapshot.quiet t key event -> true
  | snapshot, _ -> (
      let same =
        match Option.bind snapshot (fun t -> Snapshot.check t file event) with
        | Some answer -> answer
        | None -> (
            match event with
            | Fs.Lookup was -> Fs.stamp file = was
            | Identity was -> Fs.identity file = was
            | Contents _ -> assert false
            | Names was -> Fs.entries file = was
            | Listing (follow, was) -> Fs.list ~follow file |> Fs.listing = was
            | Real was -> (try Some (Fs.realpath file) with Unix.Unix_error _ -> None) = was)
      in
      same
      && (digest = None || hash file = digest)
      (* A path can become a link while still giving the same answer, for instance
         a dangling link replacing a missing file. Recheck coverage before keeping it. *)
      &&
      match (snapshot, watched) with
      | Some t, Some _ -> Snapshot.watched t file event = watched
      | _ -> true)

let find ?(equal = fun a b -> compare a b = 0) ?(valid_value = fun _ -> true) memo page input =
  match Domain.DLS.get current with
  | None -> None
  | Some run -> (
      let valid e =
        e.ambient = run.ambient && equal input e.input && valid_value e.value
        && List.for_all (valid run) e.reads
      in
      let lookup () = Memo.find memo ~scope:run.scope page ~valid in
      match Fs.observing () with
      | None -> Option.map (fun e -> e.value) (lookup ())
      | Some record ->
          Option.map
            (fun e ->
              List.iter (fun (f, event, _, _) -> record f event) e.reads;
              e.value)
            (Fs.observing_with None lookup))

let compute ?(keep = fun _ -> true) memo page input make =
  match Domain.DLS.get current with
  | None -> make ()
  | Some run ->
      let reads = Atomic.make [] and stable = Atomic.make true in
      let parent = Fs.observing () in
      let record file event =
        Option.iter (fun f -> f file event) parent;
        let event, bytes =
          match event with Fs.Contents (s, b) -> (Fs.Lookup (Some s), Some b) | _ -> (event, None)
        in
        let digest =
          match event with
          | Fs.Lookup (Some s) when not (Fs.settled ~now:run.start s) -> (
              if Mutex.protect run.guard (fun () -> Hashtbl.find_opt run.generated file = Some s)
              then None
              else if s.mtime >= run.start || s.ctime >= run.start then (
                Atomic.set stable false;
                None)
              else
                match bytes with
                | Some b -> Some (Digest.string b)
                | None -> (
                    if try (Unix.stat file).st_kind <> Unix.S_REG with Unix.Unix_error _ -> true
                    then None
                    else
                      match hash file with
                      | None ->
                          Atomic.set stable false;
                          None
                      | d -> d))
          | _ -> None
        in
        let watched =
          match run.snapshot with None -> None | Some t -> Snapshot.watched t file event
        in
        let rec push () =
          let old = Atomic.get reads in
          if not (Atomic.compare_and_set reads old ((file, event, digest, watched) :: old)) then
            push ()
        in
        push ()
      in
      let value = Fs.observing_with (Some record) make in
      if Atomic.get stable && keep value then
        Memo.add memo ~scope:run.scope page
          { ambient = run.ambient; input; reads = Atomic.get reads; value };
      value

let get ?equal ?valid_value ?keep memo page input make =
  match find ?equal ?valid_value memo page input with
  | Some v -> v
  | None -> compute ?keep memo page input make

(* Native engines return one answer per request, in order. Send only the misses,
   then put them back in their original places. *)
let batch memo ~key ~make ~record requests =
  let keyed =
    List.map
      (fun request ->
        let page, input = key request in
        (request, page, input, find memo page input))
      requests
  in
  let missing = List.filter_map (function r, _, _, None -> Some r | _ -> None) keyed in
  let results = match missing with [] -> Ok [] | _ -> make missing in
  Result.map
    (fun results ->
      let rec merge fresh = function
        | [] -> []
        | (_, _, _, Some v) :: rest -> v :: merge fresh rest
        | (_, page, input, None) :: rest -> (
            match fresh with
            | [] -> invalid_arg "stage batch: too few answers"
            | value :: more ->
                let v =
                  compute memo page input (fun () ->
                      record value;
                      value)
                in
                v :: merge more rest)
      in
      merge results keyed)
    results

let%test "a missing read, a directory listing, and a change of options each invalidate the reader" =
  Lfm_testkit.with_temp_dir "lfm-stage" @@ fun scope ->
  let file = Filename.concat scope "page.js" and memo = create () in
  let calls = ref 0 in
  let build options =
    run ~scope ~ambient:(ambient ~date:"2026-12-15" ~options) (fun () ->
        get memo "" () (fun () ->
            incr calls;
            (Fs.read file, Fs.entries scope)))
  in
  let missing = build [] in
  let same = build [] in
  Fs.write_atomic file "a";
  let found = build [] in
  Fs.write_atomic (Filename.concat scope "new") "";
  let more = build [] in
  let variant = build [ "other" ] in
  missing = (None, [])
  && same = missing
  && found = (Some "a", [ "page.js" ])
  && more = (Some "a", [ "new"; "page.js" ])
  && variant = more && !calls = 4

let%test "recent equal stamps require equal bytes and a future stamp never survives a run" =
  Lfm_testkit.with_temp_dir "lfm-race" @@ fun scope ->
  let file = Filename.concat scope "a" and memo = create () in
  Fs.write_atomic file "a";
  let stamp = Option.get (Fs.stamp file) and ambient = ambient ~date:"d" ~options:[] in
  let before = Snapshot.create scope in
  Snapshot.visit before scope (Fs.list scope);
  let check () = run ~scope ~ambient (fun () -> get memo file () (fun () -> Fs.read_exn file)) in
  let first = check () in
  Fs.write_atomic file "b";
  (* Simulate a filesystem on which both writes have the very same stamp. *)
  let second =
    run ~scope ~ambient (fun () ->
        snapshot before;
        get memo file () (fun () -> Fs.read_exn file))
  in
  let future = stamp.mtime +. 120. in
  Unix.utimes file future future;
  let third = check () in
  first = "a" && second = "b" && third = "b"
  && run ~scope ~ambient (fun () -> find memo file () = None)

let%test "one atomic product is reusable immediately, a later replacement is racy" =
  Lfm_testkit.with_temp_dir "generated" @@ fun scope ->
  let file = Filename.concat scope "x" and memo = create () in
  let build f = run ~scope ~ambient:"a" f in
  let load () = compute memo file () (fun () -> Fs.read file) in
  build (fun () ->
      Fs.write_atomic file "first";
      produced file (Option.get (Fs.stamp file));
      load ())
  = Some "first"
  && build (fun () -> find memo file ()) = Some (Some "first")
  && build (fun () ->
         produced file (Option.get (Fs.stamp file));
         Fs.write_atomic file "next";
         load ())
     = Some "next"
  && build (fun () -> find memo file ()) = None
