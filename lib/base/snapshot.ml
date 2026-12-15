(* The source digest already visits each folder. Use the same observations to validate the
   previous run's reads. Any uncertainty (including a link) falls back to asking the filesystem. *)
type t = {
  files : (string, Fs.stamp) Hashtbl.t;
  folders : (string, Fs.entry list) Hashtbl.t;
  plain : (string, unit) Hashtbl.t;
}

let create root =
  let plain = Hashtbl.create 128 in
  (try if Unix.realpath root = root then Hashtbl.add plain root () with Unix.Unix_error _ -> ());
  { files = Hashtbl.create 2048; folders = Hashtbl.create 128; plain }

let visit t dir = function
  | None -> ()
  | Some entries ->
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

let check t file event =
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
