open Lfm_base

type parsed = {
  command : Spec.command;
  verb : Spec.verb;
  positionals : string list;
  flags : (string * string option) list;
}

type t =
  | Guide of { json : bool }
  | Help of { command : Spec.command; action : Spec.action option; json : bool }
  | Run of parsed
  | Usage_error of { command : Spec.command option; json : bool; finding : Diagnostic.t }

(* By the flag itself, never its spelling: a lookup of a flag that does not exist cannot compile. *)
let has p (f : Spec.flag) = List.mem_assoc f.long p.flags
let value p (f : Spec.flag) = Option.join (List.assoc_opt f.long p.flags)

let values p (f : Spec.flag) =
  List.filter_map (fun (k, v) -> if k = f.long then v else None) p.flags

let usage_error ?command ~json message fix =
  let fix = match command with Some c -> fix ^ " Usage: " ^ Spec.usage c | None -> fix in
  Usage_error { command; json; finding = Rule.report Cli_rules.usage message ~fix }

(* Whether the caller asked for JSON, even on a command line too broken to parse. After "--" every
   word is a positional, --json included. *)
let rec wants_json = function
  | [] | "--" :: _ -> false
  | a :: rest -> a = "--json" || String.starts_with ~prefix:"--json=" a || wants_json rest

(* Every flag a command line for [c] may hold: the command's, and each action's. Which of them the
   chosen action takes is decided once the action is known. *)
let known (c : Spec.command) =
  c.flags @ List.concat_map (fun (a : Spec.action) -> a.aflags) c.actions

(* The action word: the first word that names an action and is not a flag's value. *)
let action_of (c : Spec.command) args =
  let takes (f : Spec.flag) = f.value <> None in
  let flag_of a =
    if String.length a > 2 && String.starts_with ~prefix:"--" a && not (String.contains a '=') then
      List.find_opt (fun (f : Spec.flag) -> "--" ^ f.long = a) (known c)
    else if String.length a = 2 && a.[0] = '-' then
      List.find_opt (fun (f : Spec.flag) -> f.short = Some a.[1]) (known c)
    else None
  in
  let rec go = function
    | [] | "--" :: _ -> None
    | a :: rest -> (
        match flag_of a with
        | Some f when takes f -> go (match rest with _ :: r -> r | [] -> [])
        | Some _ -> go rest
        | None when String.length a > 1 && a.[0] = '-' -> go rest
        | None -> Spec.find_action c a)
  in
  go args

let parse_command (c : Spec.command) args =
  let json = wants_json args in
  let err msg fix = usage_error ~command:c ~json msg fix in
  let is_flag x =
    (String.length x > 2 && String.starts_with ~prefix:"--" x)
    || String.length x = 2
       && x.[0] = '-'
       && List.exists (fun (f : Spec.flag) -> f.short = Some x.[1]) (known c)
  in
  let rec go flags pos = function
    | [] -> Ok (List.rev flags, List.rev pos)
    | "--" :: rest -> Ok (List.rev flags, List.rev_append pos rest)
    | a :: rest when String.length a > 2 && String.starts_with ~prefix:"--" a -> (
        let body = String.sub a 2 (String.length a - 2) in
        let name, inline =
          match String.index_opt body '=' with
          | Some i ->
              (String.sub body 0 i, Some (String.sub body (i + 1) (String.length body - i - 1)))
          | None -> (body, None)
        in
        match List.find_opt (fun (f : Spec.flag) -> f.long = name) (known c) with
        | None ->
            let names = List.map (fun (f : Spec.flag) -> f.long) (known c) in
            Error
              (err
                 (Printf.sprintf "lfm %s has no flag --%s." c.name name)
                 (match Fuzzy.closest name names with
                 | Some n -> Printf.sprintf "Did you mean --%s?" n
                 | None -> "Remove it."))
        | Some { repeat = false; _ } when List.mem_assoc name flags ->
            Error
              (err
                 (Printf.sprintf "--%s is given twice." name)
                 (Printf.sprintf "Give --%s once." name))
        | Some { value = None; _ } when inline <> None ->
            Error
              (err
                 (Printf.sprintf "--%s takes no value." name)
                 (Printf.sprintf "Write --%s alone." name))
        | Some { value = None; _ } -> go ((name, None) :: flags) pos rest
        | Some { value = Some v; _ } -> (
            match (inline, rest) with
            | Some x, _ -> go ((name, Some x) :: flags) pos rest
            (* A value may start with a dash (--rules -design); only a flag of this command is not
               one. *)
            | None, x :: rest' when not (is_flag x) -> go ((name, Some x) :: flags) pos rest'
            | None, _ ->
                Error
                  (err
                     (Printf.sprintf "--%s needs a value." name)
                     (Printf.sprintf "Write --%s %s." name v))))
    (* A short flag (-o): only where the spec gives one; it is its long flag in every other way. *)
    | a :: rest
      when String.length a = 2
           && a.[0] = '-'
           && List.exists (fun (f : Spec.flag) -> f.short = Some a.[1]) (known c) ->
        let f = List.find (fun (f : Spec.flag) -> f.short = Some a.[1]) (known c) in
        go flags pos (("--" ^ f.long) :: rest)
    | a :: _ when String.length a > 1 && a.[0] = '-' && a <> "-" ->
        Error
          (err (Printf.sprintf "%s is not a flag lfm knows." a) "Flags are long: --json, --help.")
    | a :: rest -> go flags (a :: pos) rest
  in
  match go [] [] args with
  | Error e -> e
  | Ok (flags, pos) -> (
      (* An action word picks the verb and its positionals; without one, the command's own. *)
      let chosen =
        match pos with
        | a :: rest ->
            Option.map
              (fun x -> (x, rest))
              (List.find_opt (fun (x : Spec.action) -> x.word = a) c.actions)
        | [] -> None
      in
      let names = List.map (fun (x : Spec.action) -> x.word) c.actions in
      let action, pos =
        match (chosen, c.default, pos) with
        | Some (x, rest), _, _ -> (Ok (x.verb, c.name ^ " " ^ x.word, x.args), rest)
        | None, Some verb, _ -> (Ok (verb, c.name, c.positionals), pos)
        | None, None, a :: _ ->
            ( Error
                (err
                   (Printf.sprintf "lfm %s has no action %s." c.name (Text.quote a))
                   (match Fuzzy.closest a names with
                   | Some n -> Printf.sprintf "Did you mean %s?" n
                   | None -> "Use one of: " ^ String.concat ", " names ^ ".")),
              pos )
        | None, None, [] ->
            ( Error
                (err
                   (Printf.sprintf "lfm %s needs an action." c.name)
                   ("Use one of: " ^ String.concat ", " names ^ ".")),
              pos )
      in
      match action with
      | Error e -> e
      | Ok (verb, name, positionals) -> (
          let allowed = c.flags @ match chosen with Some (x, _) -> x.Spec.aflags | None -> [] in
          match
            List.find_opt
              (fun (k, _) -> not (List.exists (fun (f : Spec.flag) -> f.long = k) allowed))
              flags
          with
          | Some (k, _) ->
              let names = List.map (fun (f : Spec.flag) -> f.long) allowed in
              let owners =
                List.filter_map
                  (fun (a : Spec.action) ->
                    if List.exists (fun (f : Spec.flag) -> f.long = k) a.aflags then
                      Some (c.name ^ " " ^ a.word)
                    else None)
                  c.actions
              in
              err
                (Printf.sprintf "lfm %s has no flag --%s." name k)
                (match Fuzzy.closest k names with
                | Some n -> Printf.sprintf "Did you mean --%s?" n
                | None when owners <> [] ->
                    Printf.sprintf "--%s belongs to lfm %s." k (String.concat " and lfm " owners)
                | None -> "Remove it.")
          | None ->
              let required =
                List.length (List.filter (fun (p : Spec.positional) -> not p.optional) positionals)
              in
              let unlimited = List.exists (fun (p : Spec.positional) -> p.many) positionals in
              let max = List.length positionals in
              let n = List.length pos in
              if n < required then
                err
                  (Printf.sprintf "lfm %s needs %s." name
                     (String.concat " and "
                        (List.filter_map
                           (fun (p : Spec.positional) ->
                             if p.optional then None else Some ("<" ^ p.pname ^ ">"))
                           positionals)))
                  "Add it."
              else if (not unlimited) && n > max then
                err
                  (Printf.sprintf "lfm %s takes %d argument%s, not %d." name max
                     (if max = 1 then "" else "s")
                     n)
                  "Remove the extra ones."
              else Run { command = c; verb; positionals = pos; flags }))

(* --help or -h before a "--": after it, every word is an argument. *)
let asks_help args =
  let rec go = function
    | [] | "--" :: _ -> false
    | ("--help" | "-h") :: _ -> true
    | _ :: rest -> go rest
  in
  go args

let parse args =
  (* Flags before the command (lfm --json compile) belong to it. *)
  (* A flag that takes a value in any command (--origin URL) takes the next word with it. *)
  let takes_value a =
    String.length a > 2
    && String.starts_with ~prefix:"--" a
    && (not (String.contains a '='))
    &&
    let name = String.sub a 2 (String.length a - 2) in
    List.exists
      (fun (c : Spec.command) ->
        List.exists (fun (f : Spec.flag) -> f.long = name && f.value <> None) (known c))
      Spec.commands
  in
  let rec split_leading acc = function
    | a :: v :: rest when takes_value a -> split_leading (v :: a :: acc) rest
    | a :: rest
      when String.starts_with ~prefix:"-" a
           && not (List.mem a [ "--help"; "-h"; "--version"; "-V" ]) ->
        split_leading (a :: acc) rest
    | rest -> (List.rev acc, rest)
  in
  let leading, rest = split_leading [] args in
  match rest with
  | [] when leading = [] -> Guide { json = false }
  | [] ->
      usage_error ~json:(wants_json leading)
        (Printf.sprintf "%s needs a command." (String.concat " " leading))
        "Run lfm for the guide and every command."
  (* lfm --help compile is lfm compile --help. *)
  | ("--help" | "-h") :: name :: more when not (String.starts_with ~prefix:"-" name) -> (
      let json = wants_json (leading @ more) in
      match Spec.find name with
      | Some c -> Help { command = c; action = action_of c more; json }
      | None ->
          usage_error ~json
            (Printf.sprintf "lfm has no command %s." (Text.quote name))
            "Run lfm for the guide and every command.")
  | ("--help" | "-h") :: more -> Guide { json = wants_json (leading @ more) }
  | ("--version" | "-V") :: more -> parse_command Spec.version (leading @ more)
  | name :: more -> (
      let rest = leading @ more in
      let json = wants_json rest in
      match Spec.find name with
      | Some c when asks_help rest -> Help { command = c; action = action_of c rest; json }
      | Some c
        when Spec.battery c
             && action_of c rest = None
             && List.for_all (fun a -> String.length a > 1 && a.[0] = '-') rest ->
          Help { command = c; action = None; json }
      | Some c -> parse_command c rest
      | None -> (
          match List.assoc_opt name Spec.retired with
          | Some instead ->
              usage_error ~json
                (Printf.sprintf "lfm has no command %s." (Text.quote name))
                (if String.starts_with ~prefix:"lfm " instead then "Run " ^ instead ^ "."
                 else Printf.sprintf "Run lfm %s." instead)
          | None ->
              let names = List.map (fun (c : Spec.command) -> c.name) Spec.commands in
              usage_error ~json
                (Printf.sprintf "lfm has no command %s." (Text.quote name))
                (match Fuzzy.closest name names with
                | Some n -> Printf.sprintf "Did you mean lfm %s? Run lfm for the guide." n
                | None -> "Run lfm for the guide and every command.")))

let%test "flags parse in any position" =
  match parse [ "compile"; "--json"; "blog"; "--strict-warnings" ] with
  | Run p -> p.positionals = [ "blog" ] && has p Spec.json && has p Spec.strict
  | _ -> false

let%test "flag values parse inline and separately" =
  match
    (parse [ "check"; "x"; "--origin=https://a" ], parse [ "check"; "x"; "--origin"; "https://a" ])
  with
  | Run a, Run b -> value a Spec.origin = Some "https://a" && value b Spec.origin = Some "https://a"
  | _ -> false

let%test "a typo gets a did-you-mean fix" =
  match parse [ "compile"; "--jsno" ] with
  | Usage_error { finding; _ } ->
      Lfm_base.Rule_id.to_string finding.rule = "lfm.usage"
      && String.starts_with ~prefix:"Did you mean --json? " finding.fix
  | _ -> false

let%test "build points at compile" =
  match parse [ "build" ] with
  | Usage_error { finding; _ } -> finding.fix = "Run lfm compile."
  | _ -> false

let%test "a missing argument is a usage error" =
  match parse [ "check" ] with Usage_error _ -> true | _ -> false

let%test "agent needs a known action" =
  match (parse [ "agent" ], parse [ "agent"; "atach" ], parse [ "agent"; "attach" ]) with
  | Usage_error _, Usage_error _, Run { verb = Agent Attach; _ } -> true
  | _ -> false

let%test "skills install is an action with its own argument; any other word is a topic" =
  (match parse [ "skills"; "install"; "x" ] with
    | Run { verb = Skills Install; positionals = [ "x" ]; _ } -> true
    | _ -> false)
  && (match parse [ "skills"; "research" ] with
    | Run { verb = Skills Print; positionals = [ "research" ]; _ } -> true
    | _ -> false)
  &&
  match parse [ "skills"; "install"; "a"; "b" ] with
  | Usage_error { finding; _ } -> finding.message = "lfm skills install takes 1 argument, not 2."
  | _ -> false

let%test
    "flags before the command belong to it; --json=… asks for JSON; a flag given twice is an error"
    =
  (match parse [ "--json"; "compile"; "blog" ] with
    | Run p -> p.command.name = "compile" && has p Spec.json && p.positionals = [ "blog" ]
    | _ -> false)
  && (match parse [ "--json" ] with Usage_error { json = true; _ } -> true | _ -> false)
  && (match parse [ "compile"; "--json=yes" ] with
    | Usage_error { json = true; _ } -> true
    | _ -> false)
  &&
  match parse [ "check"; "x"; "--origin"; "a"; "--origin"; "b" ] with
  | Usage_error { finding; _ } -> finding.message = "--origin is given twice."
  | _ -> false

let%test "--help with --json is JSON; -h after -- is an argument" =
  (match parse [ "compile"; "--help"; "--json" ] with
    | Help { json = true; _ } -> true
    | _ -> false)
  && (match parse [ "--help"; "--json" ] with Guide { json = true } -> true | _ -> false)
  &&
  match parse [ "config"; "--"; "-h" ] with
  | Run { positionals = [ "-h" ]; _ } -> true
  | _ -> false

let%test "--json after -- is a positional, never a request for JSON" =
  wants_json [ "compile"; "--json" ]
  && wants_json [ "--json=true" ]
  && (not (wants_json [ "config"; "a"; "--"; "--json" ]))
  &&
  match parse [ "config"; "a"; "b"; "c"; "--"; "--json" ] with
  | Usage_error { json; _ } -> not json
  | _ -> false

let%test "flags before the command: a value goes with its flag; --help names a command" =
  (match parse [ "--origin"; "https://x.dev"; "check"; "page" ] with
    | Run { command; _ } -> command.name = "check"
    | _ -> false)
  && (match parse [ "--help"; "compile" ] with
    | Help { command; _ } -> command.name = "compile"
    | _ -> false)
  && (match parse [ "-h"; "bogus" ] with Usage_error _ -> true | _ -> false)
  && match parse [ "--help" ] with Guide _ -> true | _ -> false

let%test "tools: each tool its own flags, -o for --out, repeatable flags, help per tool" =
  (match parse [ "tools"; "score"; "dist/"; "--min"; "90"; "-o"; "r/" ] with
    | Run { verb = Tools Score; positionals = [ "dist/" ]; flags; _ } ->
        List.assoc_opt "min" flags = Some (Some "90")
        && List.assoc_opt "out" flags = Some (Some "r/")
    | _ -> false)
  && (match parse [ "tools"; "critical"; "p.html"; "--css"; "a.css"; "--css"; "b.css" ] with
    | Run p -> values p Spec.css = [ "a.css"; "b.css" ]
    | _ -> false)
  && (match parse [ "tools"; "score"; "--help" ] with
    | Help { action = Some a; _ } -> a.word = "score"
    | _ -> false)
  && (match parse [ "tools" ] with Help { action = None; _ } -> true | _ -> false)
  && (match parse [ "tools"; "--json" ] with
    | Help { action = None; json = true; _ } -> true
    | _ -> false)
  && (match parse [ "tools"; "score"; "x"; "--inline" ] with
    | Usage_error { finding; _ } ->
        finding.message = "lfm tools score has no flag --inline."
        && Lfm_base.Text.contains finding.fix "lfm tools critical"
    | _ -> false)
  && (match parse [ "tools"; "scroe"; "x" ] with
    | Usage_error { finding; _ } -> Lfm_base.Text.contains finding.fix "Did you mean score?"
    | _ -> false)
  &&
  match parse [ "tools"; "score"; "-"; "--base"; "https://x.dev/" ] with
  | Run { positionals = [ "-" ]; _ } -> true
  | _ -> false

let%test "a flag's value may start with a dash; the next flag is still a flag" =
  (match parse [ "check"; "out"; "--rules"; "-design,-copy"; "--json" ] with
    | Run { flags; positionals = [ "out" ]; _ } ->
        List.assoc_opt "rules" flags = Some (Some "-design,-copy") && List.mem_assoc "json" flags
    | _ -> false)
  && match parse [ "check"; "out"; "--rules"; "--json" ] with Run _ -> false | _ -> true
