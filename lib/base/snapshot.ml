(* The source digest already visits each folder. Use the same observations to validate the
   previous run's reads. Any uncertainty (including a link) falls back to asking the filesystem. *)
type walk = {
  files : (string, Fs.stamp) Hashtbl.t;
  folders : (string, Fs.entry list) Hashtbl.t;
  plain : (string, unit) Hashtbl.t;
}

type change = Touched | Children of (string * Fs.kind) list

type events = {
  root : string;
  real : string;
  skip : string list;
  plain_paths : (string, string option) Hashtbl.t;
  lock : Mutex.t;
  changed : (string, change) Hashtbl.t;
  branches : string list;
}

type t = Walk of walk | Events of events

let create root =
  let plain = Hashtbl.create 128 in
  (try if Unix.realpath root = root then Hashtbl.add plain root () with Unix.Unix_error _ -> ());
  Walk { files = Hashtbl.create 2048; folders = Hashtbl.create 128; plain }

let visit t dir entries =
  match (t, entries) with
  | Events _, _ -> invalid_arg "snapshot visit"
  | Walk _, None -> ()
  | Walk t, Some entries ->
      let plain = Hashtbl.mem t.plain dir in
      let links = ref false in
      List.iter
        (fun (e : Fs.entry) ->
          let file = Filename.concat dir e.name in
          if e.kind = Link then links := true
          else (
            if plain then Hashtbl.replace t.plain file ();
            Hashtbl.replace t.files file e.stamp))
        entries;
      if not !links then Hashtbl.replace t.folders dir entries

let walked t file event =
  match event with
  | Fs.Lookup (Some s) -> Option.map (( = ) s) (Hashtbl.find_opt t.files file)
  | Identity (Some id) ->
      Option.map (fun (s : Fs.stamp) -> (s.dev, s.ino) = id) (Hashtbl.find_opt t.files file)
  | Names was ->
      Option.map
        (fun es -> List.sort compare (List.map (fun (e : Fs.entry) -> e.name) es) = was)
        (Hashtbl.find_opt t.folders file)
  | Real (Some p) when file = p && Hashtbl.mem t.plain file -> Some true
  | Listing (_, was) ->
      Option.map (fun entries -> Fs.listing (Some entries) = was) (Hashtbl.find_opt t.folders file)
  | _ -> None

let check t file event = match t with Walk w -> walked w file event | Events _ -> None

(* A directory event may stand for a whole replacement. A file event also affects
   listings up to the root (an editor can create a folder and its first file together). *)
let events ~root ~skip paths =
  let real = try Unix.realpath root with Unix.Unix_error _ -> root in
  let changed = Hashtbl.create 16 in
  let rec mark path kind =
    let parent = Filename.dirname path in
    if path <> root && path <> parent then
      let key = String.lowercase_ascii parent in
      let child = (Filename.basename path, kind) in
      match Hashtbl.find_opt changed key with
      | Some Touched -> ()
      | Some (Children more) -> Hashtbl.replace changed key (Children (child :: more))
      | None ->
          Hashtbl.replace changed key (Children [ child ]);
          mark parent Fs.Dir
  in
  let branches =
    List.filter_map
      (fun path ->
        let path =
          if path = real || not (Fs.is_under ~dir:real path) then root
          else Filename.concat root (Fs.relative ~base:real path)
        in
        let key = String.lowercase_ascii path in
        Hashtbl.replace changed key Touched;
        match Unix.lstat path with
        | { st_kind = S_REG; _ } ->
            mark path Fs.File;
            None
        | _ | (exception Unix.Unix_error _) ->
            mark path Fs.Other;
            Some (key ^ "/"))
      paths
  in
  Events
    {
      root;
      real;
      skip;
      plain_paths = Hashtbl.create 128;
      lock = Mutex.create ();
      changed;
      branches;
    }

(* A link's target can change without an event at this name. Only take the shortcut on
   ordinary paths under the watch, including a missing name under an ordinary directory. *)
let watched t file event =
  match t with
  | Walk _ -> None
  | Events e -> (
      let rec plain path =
        if path = e.root then Some (String.lowercase_ascii path)
        else
          match Hashtbl.find_opt e.plain_paths path with
          | Some b -> b
          | None ->
              let parent = Filename.dirname path in
              let b =
                parent <> path
                && Option.is_some (plain parent)
                &&
                match Unix.lstat path with
                | { st_kind = S_DIR; _ } -> true
                | { st_kind = S_REG; st_nlink = 1; _ } -> true
                | _ -> false
                | exception Unix.Unix_error (ENOENT, _, _) -> true
                | exception Unix.Unix_error _ -> false
              in
              let key = if b then Some (String.lowercase_ascii path) else None in
              Hashtbl.add e.plain_paths path key;
              key
      in
      let path =
        if e.root = e.real then file else Filename.concat e.real (Fs.relative ~base:e.root file)
      in
      if
        (not (Fs.is_under ~dir:e.root file))
        || List.exists (fun dir -> Fs.is_under ~dir path) e.skip
      then None
      else
        let key = Mutex.protect e.lock (fun () -> plain file) in
        match event with
        | Fs.Listing (true, _) -> (
            match Fs.observing_with None (fun () -> Fs.list ~follow:false file) with
            | Some entries when List.for_all (fun (entry : Fs.entry) -> entry.kind <> Link) entries
              ->
                key
            | _ -> None)
        | _ -> key)

(* Editing an existing file cannot change the names or kinds of its ancestors' entries.
   Additions, removals and ambiguous events require a fresh listing. *)
let quiet t file event =
  match t with
  | Walk _ -> false
  | Events e -> (
      (not (List.exists (fun prefix -> String.starts_with ~prefix file) e.branches))
      &&
      match Hashtbl.find_opt e.changed file with
      | Some Touched -> false
      | None -> true
      | Some (Children children) -> (
          match event with
          | Fs.Names names ->
              List.for_all (fun (n, k) -> k <> Fs.Other && List.mem n names) children
          | Listing (_, Some entries) ->
              List.for_all
                (fun (n, k) -> k <> Fs.Other && List.assoc_opt n entries = Some k)
                children
          | Identity (Some _) | Real (Some _) -> true
          | _ -> false))

let%test "a write leaves a listing intact, an addition, replacement or rescan does not" =
  Lfm_testkit.with_temp_dir "lfm-watch" @@ fun root ->
  let root = Unix.realpath root in
  let dir = Filename.concat root "p" in
  let file = Filename.concat dir "page.html" in
  Fs.write_atomic file "";
  let event = Fs.Listing (true, Fs.listing (Fs.list dir)) in
  let before = events ~root ~skip:[] [] in
  let key = Option.get (watched before dir event) in
  let unchanged paths = quiet (events ~root ~skip:[] paths) key event in
  let added = Filename.concat dir "page.js" in
  Fs.write_atomic added "";
  let link = Filename.concat root "alias" in
  Unix.symlink dir link;
  unchanged [ file ]
  && (not (unchanged [ added ]))
  && (not (unchanged [ dir ]))
  && (not (unchanged [ root ]))
  && watched before (Filename.concat link "page.html") (Fs.Lookup (Fs.stamp file)) = None
