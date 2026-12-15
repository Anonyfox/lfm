open Lfm_base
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

let read_cursor file =
  match Fs.read file with
  | None -> None
  | Some text -> (
      match String.split_on_char '\n' text with
      | digest :: blocked :: next :: progress :: seen ->
          Some { digest; blocked; next; progress; seen = List.filter (( <> ) "") seen }
      | _ -> None)

let write_cursor file c =
  try
    Fs.write_atomic file
      (String.concat "\n" (c.digest :: c.blocked :: c.next :: c.progress :: c.seen) ^ "\n")
  with Sys_error _ | Unix.Unix_error _ -> ()

(* ── The text ── *)

let feedback ~key ~root ~name ~(cursor : cursor option) (v : Verdict.t) =
  if Option.map (fun (c : cursor) -> c.digest) cursor = Some v.digest then ""
  else
    let was f = match cursor with None -> "" | Some c -> f c in
    let table keys = List.to_seq keys |> Seq.map (fun k -> (k, ())) |> Hashtbl.of_seq in
    let seen = table (match cursor with Some c -> c.seen | None -> []) in
    let keys = table (List.map key v.findings) in
    let fresh = List.filter (fun d -> not (Hashtbl.mem seen (key d))) v.findings in
    let fixed = Hashtbl.fold (fun k () n -> if Hashtbl.mem keys k then n else n + 1) seen 0 in
    let notes =
      (if v.progress <> "" && v.progress <> was (fun c -> c.progress) then [ v.progress ] else [])
      @ if v.next <> was (fun c -> c.next) then [ "next  " ^ v.next ] else []
    in
    Feedback.difference ~root ~name ~ms:v.ms ~errors:(Verdict.errors v)
      ~warnings:(Verdict.warnings v) ~fresh ~fixed ~tick:(cursor = None) ~notes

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
        write_cursor cf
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
