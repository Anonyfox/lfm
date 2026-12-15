open Lfm_base
module S = Set.Make (String)
module D = Lfm_site.Discover

(* How the agent calls the place: the page it edited, else the site's folder. *)
let place root project file =
  let base = Filename.basename root in
  match (project, file) with
  | Some (D.Site { pages; _ }), Some f -> (
      let f = if Filename.is_relative f then Filename.concat root f else f in
      match List.find_opt (fun (p : D.page) -> Fs.is_under ~dir:p.dir f) pages with
      | Some p when p.path <> "/" -> String.sub p.path 1 (String.length p.path - 1)
      | _ -> base)
  | _ -> base

(* ── What a session has seen ── *)

(* What a session last saw: the verdict's digest, the verdict it was blocked on, the next step and
   the research progress it was told, and the findings it knows. *)
type cursor = {
  digest : string;
  seen : string list;
  blocked : string;
  next : string;
  progress : string;
}

let cursor_file root harness session =
  let safe = Digest.to_hex (Digest.string session) in
  Filename.concat (Filename.concat (State.dir root) "cursors") (harness ^ "-" ^ safe)

(* The previous identities are a set. Multiplicity and ordering of new
   occurrences come from the current verdict, exactly as in Feedback.delta. *)
let read_cursor file =
  Option.bind (State.load file "C1") @@ fun bytes ->
  Option.bind (String.index_opt bytes '\n') @@ fun split ->
  let length = String.length bytes - split - 1 in
  match Json.of_string (String.sub bytes 0 split) with
  | Ok (`List [ `String digest; `String blocked; `String next; `String progress ])
    when length mod 16 = 0 ->
      let seen = List.init (length / 16) (fun i -> String.sub bytes (split + 1 + (i * 16)) 16) in
      Some { digest; blocked; next; progress; seen }
  | _ -> None

let write_cursor root file c =
  let header =
    Json.to_string
      (`List (List.map (fun s -> `String s) [ c.digest; c.blocked; c.next; c.progress ]))
  in
  State.save root file "C1" (header ^ "\n" ^ String.concat "" (S.elements (S.of_list c.seen)))

(* ── The text ── *)

let feedback ~key ~root ~name ~(cursor : cursor option) (v : Verdict.t) =
  if Option.map (fun (c : cursor) -> c.digest) cursor = Some v.digest then ""
  else
    let was f = match cursor with None -> "" | Some c -> f c in
    let seen = match cursor with None -> S.empty | Some c -> S.of_list c.seen in
    let _, delta =
      Feedback.delta ~seen
        ~previous_next:(was (fun c -> c.next))
        ~previous_progress:(was (fun c -> c.progress))
        ~progress:v.progress ~next:(Some v.next)
        (List.map (fun d -> (key d, d)) v.findings)
    in
    Feedback.difference ~root ~name ~ms:v.ms ~tick:(cursor = None) ~prefix:[] delta

let check ~par ~wait ~borrowed ~printed ~stop ~root ~file ~harness ~session =
  let cf = cursor_file root harness session in
  let cursor = read_cursor cf in
  let blocked = match cursor with Some c -> c.blocked | None -> "" in
  match Service.judge ~par ~wait ~borrowed root with
  | Error why -> if stop then "" else "lfm · not checked: " ^ why
  | Ok (_, v, _) when (not stop) && Option.map (fun c -> c.digest) cursor = Some v.digest -> ""
  | Ok (p, v, how) -> (
      let key = Feedback.identify () in
      let name = place root p file in
      let save blocked =
        write_cursor root cf
          {
            digest = v.digest;
            seen = List.map key v.findings;
            blocked;
            next = v.next;
            progress = v.progress;
          }
      in
      if not stop then (
        save blocked;
        if printed && how = `Stored then "" else feedback ~key ~root ~name ~cursor v)
      else if blocked = v.digest then ""
      else
        match
          Feedback.gate ~root ~name ~phase:v.unfinished ~next:v.next
            ~errors:(List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) v.findings)
        with
        | Some reason ->
            save v.digest;
            reason
        | None -> "")

let%test "fallback delta keeps multiplicity, counts a fixed key once and orders phase notes" =
  let key (d : Diagnostic.t) = d.message in
  let cursor =
    Some
      {
        digest = "old";
        seen = [ "gone"; "gone"; "kept" ];
        blocked = "";
        next = "collect";
        progress = "one";
      }
  in
  let warning message =
    Rule.at Lfm_compile.Compile_rules.stale "/site/p" message ~fix:"Review it."
  in
  let v : Verdict.t =
    {
      digest = "new";
      pages = 1;
      ms = 12.;
      time = 0.;
      published = false;
      scores = [];
      findings = List.map warning [ "kept"; "added"; "added" ];
      next = "design";
      progress = "two";
      unfinished = "design";
    }
  in
  let render v = feedback ~key ~root:"/site" ~name:"site" ~cursor v in
  let outputs =
    [
      render v;
      render { v with digest = "old" };
      render { v with findings = [ warning "kept" ]; next = ""; progress = "" };
    ]
  in
  outputs
  = [
      "lfm site · 0 errors · 3 warnings (fixed 1, new 2) · 12 ms\n\
       two\n\
       next  design\n\
       warn build.stale p\n\
       added\n\
       fix: Review it.";
      "";
      "lfm site · 0 errors · 1 warning (fixed 1, new 0) · 12 ms\nnext  ";
    ]
