(* A stage owns one result per page. Its ordinary inputs come from the preceding stages; its disk
   inputs are the observations made while computing that result, including on worker domains. *)
type read = string * Fs.observation * Digest.t option * string option

(* A run borrows the read lists already held by each entry, even on a hit.
   Only live builds ask for the graph. *)
type trace = {
  groups : (int, string * read list) Hashtbl.t;
  mutable edges : (string * string list) list;
  named : (Diagnostic.t, string list) Hashtbl.t;
  early : Diagnostic.t -> int -> unit;
}

let trace ~early = { groups = Hashtbl.create 256; edges = []; named = Hashtbl.create 16; early }

(* Entries carry their read lists unchanged through a hit. Index just the
   lists which came or went. Keep neither the worker callback nor its run. *)
let serial = Atomic.make 0

module Files = Map.Make (String)

type inputs = {
  groups : (int, string * read list) Hashtbl.t;
  files : (string * Fs.stamp option option) list Files.t;
  upstream : (string, string) Hashtbl.t;
  related : (Diagnostic.t, string list) Hashtbl.t;
}

let inputs ?previous (trace : trace) =
  let groups = trace.groups in
  let before, files =
    match previous with
    | None -> (Hashtbl.create 0, ref Files.empty)
    | Some t -> (t.groups, ref t.files)
  in
  let diff a b f =
    Hashtbl.iter
      (fun id (page, l) ->
        if not (Hashtbl.mem b id) then
          List.iter
            (fun (file, event, _, _) ->
              let stamp = match event with Fs.Lookup s -> Some s | _ -> None in
              files := Files.update file (f (page, stamp)) !files)
            l)
      a
  in
  let rec remove x = function [] -> [] | y :: ys when x = y -> ys | y :: ys -> y :: remove x ys in
  diff before groups (fun x -> function
    | None -> None
    | Some l -> ( match remove x l with [] -> None | l -> Some l));
  diff groups before (fun x l -> Some (x :: Option.value ~default:[] l));
  let upstream = Hashtbl.create 128 in
  List.iter
    (fun (page, files) -> List.iter (fun f -> Hashtbl.add upstream f page) files)
    trace.edges;
  { groups; files = !files; upstream; related = trace.named }

let reads t file = Option.value ~default:[] (Files.find_opt file t.files)
let stamp t file = List.find_map snd (reads t file)

let consumers t file =
  List.rev_append (List.map fst (reads t file)) (Hashtbl.find_all t.upstream file)

let related t d = Option.value ~default:[] (Hashtbl.find_opt t.related d)

type run = {
  trace : trace option;
  scope : string;
  age : Fs.stamp -> [ `Settled | `Recent | `Racy ];
  generated : (string, Fs.stamp) Hashtbl.t;
  guard : Mutex.t;
  mutable snapshot : Snapshot.t option;
  ambient : Digest.t;
}

type ('a, 'b) entry = { ambient : Digest.t; input : 'a; id : int; reads : read list; value : 'b }
type ('a, 'b) t = ('a, 'b) entry Memo.t

let current : run Thread_local.t = Thread_local.create ()
let finishers = ref []

let create () =
  let memo = Memo.create () in
  Prof.retain memo;
  finishers := (fun scope -> Memo.advance memo ~scope) :: !finishers;
  memo

let advance scope = List.iter (fun finish -> finish scope) !finishers

let forget scope =
  advance scope;
  advance scope

let with_run run f = Thread_local.with_value current run f

(* Content-addressed outputs have a different lifetime from source reads. A hit
   keeps the files its result used, without making them inputs that invalidate it.
   A worker contributes to the same set as the stage that scheduled it. *)
module Names = Set.Make (String)

type retained = Names.t

type cache = {
  access : ((string -> string option) * (string -> string -> unit)) option;
  names : retained Atomic.t;
}

let cache : cache Thread_local.t = Thread_local.create ()

let retain c names =
  let rec add () =
    let old = Atomic.get c.names in
    if not (Atomic.compare_and_set c.names old (Names.union old names)) then add ()
  in
  if not (Names.is_empty names) then add ()

let cache_lookup name =
  match Thread_local.get cache with
  | None -> fun () -> None
  | Some c ->
      retain c (Names.singleton name);
      fun () -> Option.bind c.access (fun (read, _) -> read name)

let collect access make =
  let c = { access; names = Atomic.make Names.empty } in
  let value = Thread_local.with_value cache (Some c) make in
  (value, Atomic.get c.names)

let store name bytes =
  match Thread_local.get cache with
  | Some ({ access = Some (_, write); _ } as c) ->
      retain c (Names.singleton name);
      write name bytes
  | _ -> ()

let with_cache ~load ~store make =
  let value, names = collect (Some (load, store)) make in
  (value, Names.elements names)

let worker () =
  let backend = Fs.inherit_backend () in
  let run = Thread_local.get current and observer = Fs.observing () in
  let files = Thread_local.get cache in
  fun f ->
    backend @@ fun () ->
    with_run run (fun () ->
        Thread_local.with_value cache files (fun () -> Fs.observing_with observer f))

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

let depend page files =
  match Thread_local.get current with
  | Some { trace = Some t; guard; _ } ->
      Mutex.protect guard (fun () -> t.edges <- (page, files) :: t.edges)
  | _ -> ()

let relate d pages =
  match Thread_local.get current with
  | Some { trace = Some t; guard; _ } ->
      Mutex.protect guard (fun () -> Hashtbl.replace t.named d pages)
  | _ -> ()

let early ds left =
  match Thread_local.get current with
  | Some { trace = Some t; _ } ->
      List.iter (fun (d : Diagnostic.t) -> if d.severity = Severity.Error then t.early d left) ds
  | _ -> ()

let track run page id reads =
  match run.trace with
  | Some t when reads <> [] ->
      Mutex.protect run.guard (fun () -> Hashtbl.replace t.groups id (page, reads))
  | _ -> ()

let active () = Option.is_some (Thread_local.get current)

(* Some native engines open files themselves. For a self-contained deliverable its whole
   source folder is the unit of work, including any fonts or images the engine selects. *)
let sources dir =
  Fs.files_under ~follow:true dir
  |> List.iter (fun rel -> ignore (Fs.stamp (Filename.concat dir rel)))

let run_with_clock clock ?trace ~scope ~ambient f =
  match Thread_local.get current with
  | Some r when r.scope = scope && r.ambient = ambient -> f ()
  | _ ->
      let r =
        {
          trace;
          scope;
          ambient;
          generated = Hashtbl.create 16;
          guard = Mutex.create ();
          snapshot = None;
          age = Fs.read_age ~now:(clock ());
        }
      in
      (* A cancelled run continues in the same generation. It may never
         have reached the site rules, so it cannot retire their entries. *)
      let result = with_run (Some r) f in
      advance scope;
      result

let run ?trace ~scope ~ambient f = run_with_clock Unix.gettimeofday ?trace ~scope ~ambient f

(* A content-addressed file we just installed atomically is complete before its
   first read. Only that exact stamp qualifies. Replacements remain racy. *)
let produced file stamp =
  Option.iter
    (fun run -> Mutex.protect run.guard (fun () -> Hashtbl.replace run.generated file stamp))
    (Thread_local.get current)

let snapshot s = Option.iter (fun r -> r.snapshot <- Some s) (Thread_local.get current)
let hash file = Fs.observing_with None (fun () -> Option.map Digest.string (Fs.read file))

let valid snapshot (file, event, digest, watched) =
  match (snapshot, watched) with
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

(* A rescan must also recover the paths a shell edited, so ownership
   never depends on a working watcher. Use exactly the memo validation. *)
let changed inputs =
  Hashtbl.fold
    (fun _ (_, reads) paths ->
      List.fold_left
        (fun paths ((file, _, _, _) as read) ->
          if valid None read then paths else Names.add file paths)
        paths reads)
    inputs.groups Names.empty
  |> Names.elements

let find ?(equal = fun a b -> compare a b = 0) ?(valid_value = fun _ -> true) memo page input =
  match Thread_local.get current with
  | None -> None
  | Some run -> (
      let valid e =
        e.ambient = run.ambient && equal input e.input && valid_value e.value
        && List.for_all (valid run.snapshot) e.reads
      in
      let lookup () =
        let hit = Memo.find memo ~scope:run.scope page ~valid in
        Option.iter (fun e -> track run page e.id e.reads) hit;
        hit
      in
      match Fs.observing () with
      | None -> Option.map (fun e -> e.value) (lookup ())
      | Some record ->
          Option.map
            (fun e ->
              List.iter (fun (f, event, _, _) -> record f event) e.reads;
              e.value)
            (Fs.observing_with None lookup))

let compute ?(keep = fun _ -> true) memo page input make =
  match Thread_local.get current with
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
          | Fs.Lookup (Some s) -> (
              match run.age s with
              | `Settled -> None
              | _
                when Mutex.protect run.guard (fun () ->
                         Hashtbl.find_opt run.generated file = Some s) ->
                  None
              | `Racy ->
                  Atomic.set stable false;
                  None
              | `Recent -> (
                  match bytes with
                  | Some b -> Some (Digest.string b)
                  | None -> (
                      if
                        try (Fs.observing_with None (fun () -> Fs.stat file)).st_kind <> Unix.S_REG
                        with Unix.Unix_error _ -> true
                      then None
                      else
                        match hash file with
                        | None ->
                            Atomic.set stable false;
                            None
                        | d -> d)))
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
      let reads = Atomic.get reads in
      let id = if reads = [] then 0 else Atomic.fetch_and_add serial 1 in
      track run page id reads;
      if Atomic.get stable && keep value then
        Memo.add memo ~scope:run.scope page { ambient = run.ambient; input; id; reads; value };
      value

(* A result kept on disk between processes ({!export}, {!import}): the entry with its recorded reads,
   under a name from the run's ambient, the page and the input. The input is marshalled without
   sharing so equal inputs name the same file in every process. The payload carries its own digest:
   a damaged file is a miss, never a value. *)
let disk_key page input =
  Option.map
    (fun (run : run) ->
      Digest.BLAKE128.to_hex
        (Digest.BLAKE128.string
           (Marshal.to_string (run.ambient, run.scope, page, input) [ Marshal.No_sharing ])))
    (Thread_local.get current)

let export memo page input =
  match Thread_local.get current with
  | None -> None
  | Some run ->
      Memo.find memo ~scope:run.scope page ~valid:(fun e ->
          e.input == input && e.ambient = run.ambient)
      |> Option.map (fun e ->
          let reads =
            List.map (fun (file, event, digest, _) -> (file, event, digest, None)) e.reads
          in
          let payload = Marshal.to_string (reads, e.value) [] in
          Digest.BLAKE128.string payload ^ payload)

let import ?(valid_value = fun _ -> true) memo page input bytes =
  match Thread_local.get current with
  | None -> None
  | Some run -> (
      let n = 16 in
      if String.length bytes < n then None
      else
        let payload = String.sub bytes n (String.length bytes - n) in
        if not (String.equal (String.sub bytes 0 n) (Digest.BLAKE128.string payload)) then None
        else
          (* Whatever goes wrong reading it, the result is made again. *)
          match
            let (reads : read list), value = Marshal.from_string payload 0 in
            if
              Fs.observing_with None (fun () ->
                  valid_value value && List.for_all (valid run.snapshot) reads)
            then Some (reads, value)
            else None
          with
          | None | (exception (Failure _ | Invalid_argument _ | Sys_error _ | Unix.Unix_error _)) ->
              None
          | Some (reads, value) ->
              Option.iter
                (fun record -> List.iter (fun (f, event, _, _) -> record f event) reads)
                (Fs.observing ());
              let id = if reads = [] then 0 else Atomic.fetch_and_add serial 1 in
              track run page id reads;
              Memo.add memo ~scope:run.scope page { ambient = run.ambient; input; id; reads; value };
              Some value)

let get ?equal ?valid_value ?keep memo page input make =
  match find ?equal ?valid_value memo page input with
  | Some v -> v
  | None -> compute ?keep memo page input make

(* Capture names even without a disk cache. A memory-only build may warm
   a stage subsequently used by the same site's publishing compile. *)
let get_with_files ?equal ?(valid_value = fun _ -> true) memo page input make =
  let parent = Thread_local.get cache in
  let access = Option.bind parent (fun c -> c.access) in
  let value, names =
    get ?equal
      ~valid_value:(fun (v, _) -> valid_value v)
      memo page input
      (fun () -> collect access make)
  in
  Option.iter (fun c -> retain c names) parent;
  value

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

let%test "a memory write and the next run can share a clock tick without losing the entry" =
  Fs.with_temp_tree "stage" @@ fun scope ->
  let file = Filename.concat scope "package.json" and memo = create () in
  let build f =
    let tick = (Option.get (Fs.stamp file)).mtime in
    run_with_clock (fun () -> tick) ~scope ~ambient:"a" f
  in
  let calls = ref 0 in
  let load () =
    get memo file () (fun () ->
        incr calls;
        Fs.read_exn file)
  in
  Fs.write_atomic file "one";
  assert (build load = "one");
  assert (build load = "one" && !calls = 1);
  Fs.write_atomic file "two";
  assert (build load = "two" && !calls = 2);
  (* A write after the run started must still prevent insertion. *)
  let during =
    build (fun () ->
        Fs.write_atomic file "new";
        load ())
  in
  during = "new" && build (fun () -> find memo file ()) = None

let%test "a disk stamp equal to the run's start is still racy" =
  Lfm_testkit.with_temp_dir "stage" @@ fun scope ->
  let file = Filename.concat scope "a" and memo = create () in
  Fs.write_atomic file "one";
  let s = Option.get (Fs.stamp file) in
  let build f = run_with_clock (fun () -> max s.mtime s.ctime) ~scope ~ambient:"a" f in
  build (fun () -> get memo file () (fun () -> Fs.read_exn file)) = "one"
  && build (fun () -> find memo file ()) = None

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

let%test "a hit keeps its edges, a changed read drops the old edge, the previous graph stays intact"
    =
  Lfm_testkit.with_temp_dir "lfm-inputs" @@ fun scope ->
  let memo = create () in
  let a = Filename.concat scope "a" and b = Filename.concat scope "b" in
  let build ?previous file =
    let trace = trace ~early:(fun _ _ -> ()) in
    run ~trace ~scope ~ambient:"a" (fun () ->
        ignore (get memo "page" file (fun () -> Fs.stamp file)));
    inputs ?previous trace
  in
  let i = build a in
  let j = build ~previous:i a in
  let k = build ~previous:j b in
  consumers i a = [ "page" ]
  && consumers j a = [ "page" ]
  && consumers k a = []
  && consumers k b = [ "page" ]
  && stamp k b = Some None

let%test "the watcher's concurrent lookup cannot connect two pages on the same domain" =
  Lfm_testkit.with_temp_dir "lfm-thread" @@ fun scope ->
  let a = Filename.concat scope "a" and b = Filename.concat scope "b" in
  let trace = trace ~early:(fun _ _ -> ()) and isolated = ref false in
  let memo = create () in
  run ~trace ~scope ~ambient:"a" (fun () ->
      compute memo "page" () (fun () ->
          let watcher () =
            isolated := not (active ());
            ignore (Fs.stamp b)
          in
          Thread.join (Thread.create watcher ());
          ignore (Fs.stamp a)));
  let graph = inputs trace in
  !isolated && consumers graph b = [] && consumers graph a = [ "page" ]
