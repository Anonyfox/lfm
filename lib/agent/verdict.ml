(* A compile's verdict (section 8): what the sources with one digest compile to. Stored per digest in
   the state directory, so the hook, lfm dev and lfm compile never compile the same sources twice,
   and appended to the event stream. *)
open Lfm_base

type score = {
  path : string;
  intensity : Intensity.t;
  performance : int option;
  accessibility : int option;
  best_practices : int option;
  seo : int option;
}

type t = {
  digest : string;
  pages : int;
  ms : float;  (** How long the compile took. *)
  findings : Diagnostic.t list;
  published : bool;
  time : float;  (** When it was made, seconds since the epoch. *)
  next : string;  (** The next step, as lfm compile says it. *)
  progress : string;  (** The research a page in the research phase has, or [""]. *)
  unfinished : string;
      (** The earliest phase a page is still in, or [""] once every page is built. *)
  scores : score list;  (** Each page's Lighthouse scores and intensity, for /_dev/. *)
}

let errors v =
  List.length (List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) v.findings)

let warnings v = List.length v.findings - errors v
let opt_int = function Some n -> `Int n | None -> `Null

let score_json s : Json.t =
  `Assoc
    [
      ("path", `String s.path);
      ("intensity", `String (Intensity.to_string s.intensity));
      ("performance", opt_int s.performance);
      ("accessibility", opt_int s.accessibility);
      ("bestPractices", opt_int s.best_practices);
      ("seo", opt_int s.seo);
    ]

let score_of_json : Json.t -> score option = function
  | `Assoc l -> (
      let num k =
        match List.assoc_opt k l with
        | Some (`Int n) -> Ok (Some n)
        | Some `Null -> Ok None
        | _ -> Error ()
      in
      match
        ( List.assoc_opt "path" l,
          Option.bind
            (match List.assoc_opt "intensity" l with Some (`String s) -> Some s | _ -> None)
            Intensity.of_string,
          (num "performance", num "accessibility", num "bestPractices", num "seo") )
      with
      | ( Some (`String path),
          Some intensity,
          (Ok performance, Ok accessibility, Ok best_practices, Ok seo) ) ->
          Some { path; intensity; performance; accessibility; best_practices; seo }
      | _ -> None)
  | _ -> None

let to_json v : Json.t =
  `Assoc
    [
      ("digest", `String v.digest);
      ("pages", `Int v.pages);
      ("ms", `Float v.ms);
      ("published", `Bool v.published);
      ("time", `Float v.time);
      ("next", `String v.next);
      ("progress", `String v.progress);
      ("unfinished", `String v.unfinished);
      ("findings", `List (List.map Diagnostic.to_json v.findings));
      ("scores", `List (List.map score_json v.scores));
    ]

let of_json (j : Json.t) =
  let num = function `Float f -> Some f | `Int i -> Some (float_of_int i) | _ -> None in
  match j with
  | `Assoc l -> (
      match
        ( List.assoc_opt "digest" l,
          List.assoc_opt "pages" l,
          Option.bind (List.assoc_opt "ms" l) num,
          List.assoc_opt "published" l,
          Option.bind (List.assoc_opt "time" l) num,
          List.assoc_opt "findings" l,
          (List.assoc_opt "next" l, List.assoc_opt "progress" l, List.assoc_opt "unfinished" l),
          List.assoc_opt "scores" l )
      with
      | ( Some (`String digest),
          Some (`Int pages),
          Some ms,
          Some (`Bool published),
          Some time,
          Some (`List fs),
          (Some (`String next), Some (`String progress), Some (`String unfinished)),
          Some (`List ss) ) ->
          (* A verdict from an lfm without these fields is not read: the sources compile again. *)
          let findings = List.filter_map Diagnostic.of_json fs
          and scores = List.filter_map score_of_json ss in
          if List.length findings = List.length fs && List.length scores = List.length ss then
            Some
              { digest; pages; ms; findings; published; time; next; progress; unfinished; scores }
          else None
      | _ -> None)
  | _ -> None

(* ── The store: the newest few verdicts, one file each ── *)

let keep = 8
let dir root = Filename.concat (State.dir root) "verdicts"
let path root digest = Filename.concat (dir root) (digest ^ ".json")

let find root digest =
  Option.bind
    (Fs.read (path root digest))
    (fun s -> Option.bind (Result.to_option (Json.of_string s)) of_json)

(* The verdicts held, newest first. *)
let all root =
  let d = dir root in
  (match Sys.readdir d with a -> Array.to_list a | exception Sys_error _ -> [])
  |> List.filter (fun f -> Filename.check_suffix f ".json")
  |> List.filter_map (fun f ->
      match Unix.stat (Filename.concat d f) with
      | st -> Some (st.st_mtime, f)
      | exception Unix.Unix_error _ -> None)
  |> List.sort (fun (a, _) (b, _) -> compare b a)
  |> List.map snd

let latest root =
  match all root with f :: _ -> find root (Filename.remove_extension f) | [] -> None

let store root v =
  Fs.write_atomic (path root v.digest) (Json.to_string (to_json v));
  List.iteri
    (fun i f ->
      if i >= keep then try Sys.remove (Filename.concat (dir root) f) with Sys_error _ -> ())
    (all root)

(* ── The event stream: one line per compile, rotated at a fixed size ── *)

let events root = State.file root "events.jsonl"

let append root v =
  State.append root "events.jsonl"
    (Json.to_string
       (`Assoc
          [
            ("time", `Float v.time);
            ("digest", `String v.digest);
            ("pages", `Int v.pages);
            ("errors", `Int (errors v));
            ("warnings", `Int (warnings v));
            ("ms", `Float v.ms);
            ("published", `Bool v.published);
          ]))

(* ── Tests ── *)

let%test "a verdict reads back with its scores; one written without them compiles again" =
  let v =
    {
      digest = "d";
      pages = 1;
      ms = 3.;
      findings = [];
      published = true;
      time = 1.;
      next = "deploy";
      progress = "";
      unfinished = "";
      scores =
        [
          {
            path = "/";
            intensity = Intensity.Immersive;
            performance = Some 98;
            accessibility = Some 100;
            best_practices = None;
            seo = Some 91;
          };
        ];
    }
  in
  let without =
    match to_json v with `Assoc l -> `Assoc (List.filter (fun (k, _) -> k <> "scores") l) | j -> j
  in
  of_json (to_json v) = Some v && of_json without = None
