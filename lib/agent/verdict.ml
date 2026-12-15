(* A compile's verdict (section 8). The fallback service reuses stored verdicts by source
   digest. Live builds identify each run by build and start time. Both append to the event stream. *)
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

(* One exact verdict. Concurrent readers see either complete generation. *)
let path root = State.file root "verdict"

let latest root =
  Option.bind
    (State.load (path root) "V1")
    (fun s -> Option.bind (Result.to_option (Json.of_string s)) of_json)

let find root digest = match latest root with Some v when v.digest = digest -> Some v | _ -> None
let store root v = State.save root (path root) "V1" (Json.to_string (to_json v))

(* ── The event stream: one line per compile, rotated at a fixed size ── *)

let events root = State.file root "events.jsonl"

let event v : Json.t =
  `Assoc
    [
      ("time", `Float v.time);
      ("digest", `String v.digest);
      ("pages", `Int v.pages);
      ("errors", `Int (errors v));
      ("warnings", `Int (warnings v));
      ("ms", `Float v.ms);
      ("published", `Bool v.published);
    ]

let append root v = State.append root "events.jsonl" (Json.to_string (event v))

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

let%test "a newer verdict replaces the first and damaged state is a miss" =
  Testsite.with_state @@ fun d ->
  let first =
    {
      digest = "a";
      pages = 1;
      ms = 3.;
      findings = [];
      published = true;
      time = 1.;
      next = "done";
      progress = "";
      unfinished = "";
      scores = [];
    }
  in
  let second = { first with digest = "b"; pages = 2 } in
  store d first;
  let ok = find d "a" = Some first in
  store d second;
  ok
  && find d "a" = None
  && latest d = Some second
  && Fs.entries (State.dir d) = [ "verdict" ]
  &&
  (Fs.write_atomic (path d) "V1broken";
   latest d = None)
