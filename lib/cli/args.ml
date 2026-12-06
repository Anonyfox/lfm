open Lfm_base

type parsed = {
  command : Spec.command;
  action : string option;
  positionals : string list;
  flags : (string * string option) list;
}

type t =
  | Guide
  | Help of Spec.command
  | Run of parsed
  | Usage_error of { command : Spec.command option; json : bool; finding : Diagnostic.t }

let has p name = List.mem_assoc name p.flags
let value p name = Option.join (List.assoc_opt name p.flags)

(* Edit distance, for "did you mean". Inputs are short, so the quadratic table is fine. *)
let distance a b =
  let la = String.length a and lb = String.length b in
  let d = Array.make_matrix (la + 1) (lb + 1) 0 in
  for i = 0 to la do
    d.(i).(0) <- i
  done;
  for j = 0 to lb do
    d.(0).(j) <- j
  done;
  for i = 1 to la do
    for j = 1 to lb do
      let c = if a.[i - 1] = b.[j - 1] then 0 else 1 in
      d.(i).(j) <- min (min (d.(i - 1).(j) + 1) (d.(i).(j - 1) + 1)) (d.(i - 1).(j - 1) + c)
    done
  done;
  d.(la).(lb)

let closest word candidates =
  List.fold_left
    (fun best c ->
      let k = distance word c in
      match best with Some (_, bk) when bk <= k -> best | _ when k <= 2 -> Some (c, k) | _ -> best)
    None candidates
  |> Option.map fst

let usage_error ?command ~json message fix =
  let fix = match command with Some c -> fix ^ " Usage: " ^ Spec.usage c | None -> fix in
  Usage_error
    {
      command;
      json;
      finding =
        { rule = Rule_id.v "lfm.usage"; severity = Severity.Error; location = None; message; fix };
    }

let parse_command (c : Spec.command) args =
  let json = List.mem "--json" args in
  let err msg fix = usage_error ~command:c ~json msg fix in
  let rec go flags pos = function
    | [] -> Ok (List.rev flags, List.rev pos)
    | "--" :: rest -> Ok (List.rev flags, List.rev_append pos rest)
    | a :: rest when String.length a > 2 && String.sub a 0 2 = "--" -> (
        let body = String.sub a 2 (String.length a - 2) in
        let name, inline =
          match String.index_opt body '=' with
          | Some i ->
              (String.sub body 0 i, Some (String.sub body (i + 1) (String.length body - i - 1)))
          | None -> (body, None)
        in
        match List.find_opt (fun (f : Spec.flag) -> f.long = name) c.flags with
        | None ->
            let names = List.map (fun (f : Spec.flag) -> f.long) c.flags in
            Error
              (err
                 (Printf.sprintf "lfm %s has no flag --%s." c.name name)
                 (match closest name names with
                 | Some n -> Printf.sprintf "Did you mean --%s?" n
                 | None -> "Remove it."))
        | Some { value = None; _ } when inline <> None ->
            Error
              (err
                 (Printf.sprintf "--%s takes no value." name)
                 (Printf.sprintf "Write --%s alone." name))
        | Some { value = None; _ } -> go ((name, None) :: flags) pos rest
        | Some { value = Some v; _ } -> (
            match (inline, rest) with
            | Some x, _ -> go ((name, Some x) :: flags) pos rest
            | None, x :: rest' when not (String.length x > 1 && x.[0] = '-') ->
                go ((name, Some x) :: flags) pos rest'
            | None, _ ->
                Error
                  (err
                     (Printf.sprintf "--%s needs a value." name)
                     (Printf.sprintf "Write --%s %s." name v))))
    | a :: _ when String.length a > 1 && a.[0] = '-' && a <> "-" ->
        Error
          (err (Printf.sprintf "%s is not a flag lfm knows." a) "Flags are long: --json, --help.")
    | a :: rest -> go flags (a :: pos) rest
  in
  match go [] [] args with
  | Error e -> e
  | Ok (flags, pos) -> (
      let action, pos =
        match (c.actions, pos) with
        | [], _ -> (Ok None, pos)
        | acts, a :: rest when List.mem_assoc a acts -> (Ok (Some a), rest)
        | acts, a :: _ ->
            let names = List.map fst acts in
            ( Error
                (err
                   (Printf.sprintf "lfm %s has no action %S." c.name a)
                   (match closest a names with
                   | Some n -> Printf.sprintf "Did you mean %s?" n
                   | None -> "Use one of: " ^ String.concat ", " names ^ ".")),
              pos )
        | acts, [] ->
            ( Error
                (err
                   (Printf.sprintf "lfm %s needs an action." c.name)
                   ("Use one of: " ^ String.concat ", " (List.map fst acts) ^ ".")),
              pos )
      in
      match action with
      | Error e -> e
      | Ok action ->
          let required =
            List.length (List.filter (fun (p : Spec.positional) -> not p.optional) c.positionals)
          in
          let unlimited = List.exists (fun (p : Spec.positional) -> p.many) c.positionals in
          let max = List.length c.positionals in
          let n = List.length pos in
          if n < required then
            err
              (Printf.sprintf "lfm %s needs %s." c.name
                 (String.concat " and "
                    (List.filter_map
                       (fun (p : Spec.positional) ->
                         if p.optional then None else Some ("<" ^ p.pname ^ ">"))
                       c.positionals)))
              "Add it."
          else if (not unlimited) && n > max then
            err
              (Printf.sprintf "lfm %s takes %d argument%s, not %d." c.name max
                 (if max = 1 then "" else "s")
                 n)
              "Remove the extra ones."
          else Run { command = c; action; positionals = pos; flags })

let parse = function
  | [] -> Guide
  | ("--help" | "-h") :: _ -> Guide
  | ("--version" | "-V") :: rest -> parse_command (Option.get (Spec.find "version")) rest
  | name :: rest -> (
      let json = List.mem "--json" rest in
      match Spec.find name with
      | Some c when List.mem "--help" rest || List.mem "-h" rest -> Help c
      | Some c -> parse_command c rest
      | None -> (
          match List.assoc_opt name Spec.retired with
          | Some instead ->
              usage_error ~json
                (Printf.sprintf "lfm has no command %S." name)
                (if String.length instead > 4 && String.sub instead 0 4 = "lfm " then
                   "Run " ^ instead ^ "."
                 else Printf.sprintf "Run lfm %s." instead)
          | None ->
              let names = List.map (fun (c : Spec.command) -> c.name) Spec.commands in
              usage_error ~json
                (Printf.sprintf "lfm has no command %S." name)
                (match closest name names with
                | Some n -> Printf.sprintf "Did you mean lfm %s? Run lfm for the guide." n
                | None -> "Run lfm for the guide and every command.")))

let%test "flags parse in any position" =
  match parse [ "compile"; "--json"; "blog"; "--strict-warnings" ] with
  | Run p -> p.positionals = [ "blog" ] && has p "json" && has p "strict-warnings"
  | _ -> false

let%test "flag values parse inline and separately" =
  match
    (parse [ "check"; "x"; "--origin=https://a" ], parse [ "check"; "x"; "--origin"; "https://a" ])
  with
  | Run a, Run b -> value a "origin" = Some "https://a" && value b "origin" = Some "https://a"
  | _ -> false

let%test "a typo gets a did-you-mean fix" =
  match parse [ "compile"; "--jsno" ] with
  | Usage_error { finding; _ } ->
      Lfm_base.Rule_id.to_string finding.rule = "lfm.usage"
      && String.length finding.fix > 0
      && String.sub finding.fix 0 21 = "Did you mean --json? "
  | _ -> false

let%test "build points at compile" =
  match parse [ "build" ] with
  | Usage_error { finding; _ } -> finding.fix = "Run lfm compile."
  | _ -> false

let%test "a missing argument is a usage error" =
  match parse [ "check" ] with Usage_error _ -> true | _ -> false

let%test "agent needs a known action" =
  match (parse [ "agent" ], parse [ "agent"; "atach" ], parse [ "agent"; "attach" ]) with
  | Usage_error _, Usage_error _, Run { action = Some "attach"; _ } -> true
  | _ -> false
