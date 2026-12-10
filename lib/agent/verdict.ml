(* A compile's verdict (section 8): what the sources with one digest compile to. Stored per digest in
   the state directory, so the hook, lfm dev and lfm compile never compile the same sources twice,
   and appended to the event stream. *)
open Lfm_base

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
}

let errors v =
  List.length (List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) v.findings)

let warnings v = List.length v.findings - errors v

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
          (List.assoc_opt "next" l, List.assoc_opt "progress" l, List.assoc_opt "unfinished" l) )
      with
      | ( Some (`String digest),
          Some (`Int pages),
          Some ms,
          Some (`Bool published),
          Some time,
          Some (`List fs),
          (Some (`String next), Some (`String progress), Some (`String unfinished)) ) ->
          (* A verdict from an lfm without these fields is not read: the sources compile again. *)
          let findings = List.filter_map Diagnostic.of_json fs in
          if List.length findings = List.length fs then
            Some { digest; pages; ms; findings; published; time; next; progress; unfinished }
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
