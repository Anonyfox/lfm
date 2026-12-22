(* One media run's shared state: the files its pages reference (sources), what it found, its cache
   and its index. Every stage reads and adds to it; probing and digests live here because every stage
   asks for them. *)
open Lfm_base
module I = Lfm_native.Image

type page = {
  path : string;
  dir : string;
  html : Lfm_html.Html.node list;
  config_dirs : string -> string list;
}

type source = {
  abs : string;
  display : string;
  mutable pages : string list;
  mutable info : (I.info, string) Stdlib.result option;
  mutable digest : string option;
  stamp : Fs.stamp option;
}

type t = {
  root : string;
  real_root : string;
  outdir : string;
  cache : string;
  index : Index.t;
  sources : (string, source) Hashtbl.t;
  lock : Mutex.t;
  mutable findings : Diagnostic.t list;
  seen : (Diagnostic.t, unit) Hashtbl.t;
  read : int Atomic.t;
  mutable written : string list;
}

let create ~root ~outdir =
  let root = Fs.absolute root in
  {
    root;
    real_root = (try Fs.realpath root with Unix.Unix_error _ -> root);
    outdir = Fs.absolute outdir;
    cache = Filename.concat root ".lfm/img";
    index = Fs.observing_with None (fun () -> Index.load (Filename.concat root ".lfm/index"));
    sources = Hashtbl.create 64;
    lock = Mutex.create ();
    findings = [];
    seen = Hashtbl.create 16;
    read = Atomic.make 0;
    written = [];
  }

let root t = t.root
let real_root t = t.real_root
let outdir t = t.outdir
let cache t = t.cache
let read t = Atomic.get t.read
let written t = t.written
let locked t f = Mutex.protect t.lock f

let report t d =
  if not (Hashtbl.mem t.seen d) then (
    Hashtbl.replace t.seen d ();
    t.findings <- d :: t.findings)

let findings t = List.rev t.findings

let source t ?display abs =
  locked t @@ fun () ->
  match Hashtbl.find_opt t.sources abs with
  | Some s -> s
  | None ->
      let s =
        {
          abs;
          display = Option.value display ~default:abs;
          pages = [];
          info = None;
          digest = None;
          stamp = Fs.stamp abs;
        }
      in
      Hashtbl.replace t.sources abs s;
      s

let all t =
  Hashtbl.fold (fun _ s acc -> s :: acc) t.sources []
  |> List.sort (fun (a : source) b -> compare a.abs b.abs)

let write_cached t ~file name text =
  let path = Filename.concat t.cache name in
  match
    if not (Sys.file_exists path) then (
      Fs.write_atomic path text;
      Option.iter (Stage.produced path) (Fs.observing_with None (fun () -> Fs.stamp path)))
  with
  | () ->
      t.written <- name :: t.written;
      Some path
  | exception Sys_error e ->
      report t
        (Rule.at Compile_rules.image file
           (Printf.sprintf "%s could not be written to lfm's cache: %s." name e)
           ~fix:"Check that .lfm/ is writable and the disk has space.");
      None

let probe t =
  let to_probe =
    List.filter_map
      (fun (s : source) ->
        if not (Ext.image s.abs) then None
        else
          match Index.find ~stamp:s.stamp t.index s.abs with
          | Some { probed = Some i; _ } ->
              s.info <- Some (Ok i);
              None
          | _ -> Some (s, s.abs))
      (all t)
  in
  ignore (Atomic.fetch_and_add t.read (List.length to_probe));
  (match I.probe to_probe with
  | Ok infos -> List.iter (fun ((s : source), i) -> s.info <- Some i) infos
  | Error e ->
      report t
        (Rule.report Compile_rules.engine e ~fix:"Report this to lfm with the image that caused it.");
      List.iter (fun ((s : source), _) -> s.info <- Some (Error e)) to_probe);
  (* A CMYK JPEG is known from its header, so it is reported on every compile, encoded or cached. *)
  all t
  |> List.sort (fun (a : source) b -> compare a.display b.display)
  |> List.iter (fun (s : source) ->
      match s.info with
      | Some (Ok { cmyk = true; _ }) ->
          report t
            (Rule.at Compile_rules.images_cmyk s.display
               (Printf.sprintf "%s is a CMYK JPEG; its colours are converted only approximately."
                  s.display)
               ~fix:"Export it as an sRGB JPEG.")
      | _ -> ())

let digest t (s : source) =
  match locked t (fun () -> s.digest) with
  | Some d -> d
  | None ->
      let d =
        match Index.find ~stamp:s.stamp t.index s.abs with
        | Some { digest = Some d; _ } -> d
        | _ ->
            Atomic.incr t.read;
            Digest.to_hex (Fs.digest ?stamp:s.stamp s.abs)
      in
      locked t (fun () -> s.digest <- Some d);
      d

let save_index ?now t =
  Index.save ?now t.index
    (List.filter_map
       (fun (s : source) ->
         let probed = match s.info with Some (Ok i) -> Some i | _ -> None in
         match s.stamp with
         | Some stamp when probed <> None || s.digest <> None ->
             Some (s.abs, { Index.stamp; digest = s.digest; probed })
         | _ -> None)
       (all t))
