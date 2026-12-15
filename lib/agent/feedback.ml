open Lfm_base

let identity excerpt (d : Diagnostic.t) =
  let file = match d.location with None -> "" | Some l -> l.file in
  Digest.to_hex
    (Digest.string (String.concat "\000" [ Rule_id.to_string d.rule; file; d.message; excerpt ]))

let identify () =
  let lines = Hashtbl.create 16 in
  let source file =
    match Hashtbl.find_opt lines file with
    | Some a -> a
    | None ->
        let a =
          match Fs.read file with
          | None -> [||]
          | Some s -> Array.of_list (String.split_on_char '\n' s)
        in
        Hashtbl.add lines file a;
        a
  in
  fun (d : Diagnostic.t) ->
    let excerpt =
      match d.location with
      | Some { file; at = Some p } ->
          let a = source file in
          if p.line > 0 && p.line <= Array.length a then String.trim a.(p.line - 1) else ""
      | _ -> ""
    in
    identity excerpt d

(* A finding's place relative to the site, however its folder is spelled. *)
let where root (d : Diagnostic.t) =
  match d.location with
  | Some { file; at } ->
      Lfm_base.Human.where ~root
        ?line:(Option.map (fun (p : Diagnostic.position) -> p.line) at)
        file
  | None -> ""

(* The line a finding points at, trimmed: what the agent would look at. *)
let excerpt (d : Diagnostic.t) =
  match d.location with
  | Some { file; at = Some p } -> (
      match Fs.read file with
      | Some text -> (
          match List.nth_opt (String.split_on_char '\n' text) (p.line - 1) with
          | Some l ->
              let l = String.trim l in
              if l = "" then None
              else Some (if Utf8.length l > 120 then Utf8.sub l 0 117 ^ "…" else l)
          | None -> None)
      | None -> None)
  | _ -> None

let finding root (d : Diagnostic.t) =
  String.concat "\n"
    (List.filter (( <> ) "")
       [
         Printf.sprintf "%s %s %s" (Severity.to_string d.severity) (Rule_id.to_string d.rule)
           (where root d);
         d.message;
         (match excerpt d with Some l -> "  | " ^ l | None -> "");
         "fix: " ^ d.fix;
       ])

let cap s =
  let plain = String.map (function '\027' -> ' ' | c -> c) s in
  if String.length plain <= 600 || Utf8.length plain <= 600 then plain
  else Utf8.sub plain 0 597 ^ "…"

let plural = Lfm_base.Human.plural

let error root d rest =
  let more =
    if rest = 0 then ""
    else Printf.sprintf "\n+%s · lfm compile shows all" (plural rest "more error")
  in
  let text = finding root d in
  (if Utf8.length text + Utf8.length more > 600 then Utf8.sub text 0 (597 - Utf8.length more) ^ "…"
   else text)
  ^ more

let append text line =
  let room = 598 - Utf8.length line in
  let text =
    if room < 1 then "" else if Utf8.length text <= room then text else Utf8.sub text 0 room ^ "…"
  in
  cap (if text = "" then line else text ^ "\n" ^ line)

let frames paths text =
  match paths with
  | [] -> text
  | p :: rest ->
      let more =
        if rest = [] then "" else Printf.sprintf " +%d more · /_dev/frames/" (List.length rest)
      in
      append text
        ("frames  .lfm/frames/" ^ Lfm_compile.Build.frame_dir p ^ "/{phone,tablet,desktop}.png"
       ^ more)

let early ?(drawing = []) root d left =
  let tail =
    if left = 0 then "\nstill checking site rules"
    else
      Printf.sprintf "\nstill checking %s · the next tool's answer has the rest"
        (plural left "page")
  in
  let tail = frames drawing tail in
  let text = finding root d in
  (if Utf8.length text + Utf8.length tail > 600 then Utf8.sub text 0 (597 - Utf8.length tail) ^ "…"
   else text)
  ^ tail

let gate ~root ~name ~errors ~phase ~next =
  match errors with
  | (first : Diagnostic.t) :: _ ->
      Some
        (cap
           (Printf.sprintf "%s has %s: %s %s %s Fix it before finishing; lfm compile shows all."
              name
              (plural (List.length errors) "error")
              (Rule_id.to_string first.rule) (where root first) first.message))
  | [] when phase <> "" ->
      Some
        (cap
           (Printf.sprintf
              "%s is still in the %s phase, so it is not done. next  %s. Continue with it; if only \
               the user can unblock it, say what they need to decide and finish."
              name phase next))
  | [] -> None

module S = Set.Make (String)

type delta = {
  errors : int;
  warnings : int;
  fresh : Diagnostic.t list;
  fixed : int;
  notes : string list;
}

let delta ?present ~seen ~previous_next ~previous_progress ~progress ~next findings =
  (* Keep occurrences in verdict order, but count a disappeared identity once.
     Live ownership can change without a finding leaving the site. *)
  let current = List.fold_left (fun s (key, _) -> S.add key s) S.empty findings in
  let present = match present with Some exists -> exists | None -> fun k -> S.mem k current in
  let fixed = S.fold (fun k n -> if present k then n else n + 1) seen 0 in
  let fresh = List.filter_map (fun (key, d) -> if S.mem key seen then None else Some d) findings in
  let errors =
    List.fold_left
      (fun n (_, (d : Diagnostic.t)) -> if d.severity = Severity.Error then n + 1 else n)
      0 findings
  in
  let notes =
    (if progress <> "" && progress <> previous_progress then [ progress ] else [])
    @ match next with Some step when step <> previous_next -> [ "next  " ^ step ] | _ -> []
  in
  (current, { errors; warnings = List.length findings - errors; fresh; fixed; notes })

let difference ~root ~name ~ms ~tick ~prefix { errors; warnings; fresh; fixed; notes } =
  let notes = prefix @ notes in
  match List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) fresh with
  | first :: rest -> error root first (List.length rest)
  | [] ->
      let head =
        if fresh <> [] || fixed > 0 then
          [
            Printf.sprintf "lfm %s · %s · %s (fixed %d, new %d) · %.0f ms" name
              (plural errors "error") (plural warnings "warning") fixed (List.length fresh) ms;
          ]
        else if tick && errors = 0 then [ Printf.sprintf "lfm ✓ %s · %.0f ms" name ms ]
        else []
      in
      let first = match fresh with [] -> [] | d :: _ -> [ finding root d ] in
      cap (String.concat "\n" (head @ notes @ first))
