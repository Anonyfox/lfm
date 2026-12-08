(* copyBans, copyRequires and copyAllow, read once per page into what the copy rules apply. An
   entry lfm cannot apply is a copy.config error at its key and is left out, never half-applied. *)
open Lfm_base
module C = Lfm_site.Config
module R = Lfm_check.Copy_rules

let at (c : C.t) = C.location c.origin

type entry = {
  path : string;  (** copyBans[2], for messages. *)
  obj : C.t;
  report : C.t -> string -> string -> unit;  (** Where, what, fix. *)
  texts : (string, string option) Hashtbl.t;  (** Each key read once, so a mistake is told once. *)
}

(* Every key an entry may hold; another is a typo, named with the nearest real key. *)
let known e keys =
  match e.obj.value with
  | Object members ->
      List.iter
        (fun (k, (m : C.member)) ->
          if not (List.mem k keys) then
            e.report m.v
              (Printf.sprintf "%s has the key %s, which lfm does not read." e.path (Text.quote k))
              (match Fuzzy.closest k keys with
              | Some near -> Printf.sprintf "Did you mean %s?" (Text.quote near)
              | None -> "Use " ^ String.concat ", " keys ^ "."))
        members
  | _ -> ()

let field e k = C.get e.obj [ k ]

let text e k =
  match Hashtbl.find_opt e.texts k with
  | Some t -> t
  | None ->
      let t =
        match field e k with
        | None -> None
        | Some { value = String s; _ } -> Some s
        | Some v ->
            e.report v
              (Printf.sprintf "%s.%s is not a string." e.path k)
              "Write it as a JSON string.";
            None
      in
      Hashtbl.replace e.texts k t;
      t

(* Present but not a string: already reported by [text], so no "has no …" on top of it. *)
let mistyped e k =
  match field e k with Some { value = String _; _ } | None -> false | Some _ -> true

let count e k =
  match field e k with
  | None -> Ok None
  | Some { value = Int n; _ } when n >= 0 -> Ok (Some n)
  | Some v ->
      e.report v
        (Printf.sprintf "%s.%s is not a whole number of zero or more." e.path k)
        "Write the count as a JSON integer, such as 1.";
      Error ()

let severity e =
  match field e "severity" with
  | Some { value = String "error"; _ } -> Some true
  | Some { value = String "warning"; _ } -> Some false
  | Some v ->
      e.report v
        (Printf.sprintf "%s.severity is neither error nor warning." e.path)
        "Use \"error\" to block the compile or \"warning\" to advise.";
      None
  | None ->
      e.report e.obj
        (Printf.sprintf "%s has no severity." e.path)
        "Add \"severity\": \"error\" or \"warning\": every entry says how much it matters.";
      None

let selector e =
  match text e "selector" with
  | None -> Ok None
  | Some s -> (
      match Lfm_check.Selector.parse s with
      | Ok t -> Ok (Some t)
      | Error m ->
          e.report
            (Option.get (field e "selector"))
            (Printf.sprintf "%s.selector: %s" e.path m)
            "Scope the entry with a selector lfm reads, such as \".cta\" or \"footer p\".";
          Error ())

let regex e k =
  match text e k with
  | Some r when String.trim r <> "" -> (
      match Lfm_check.Copy_engine.validate_regex r with
      | Ok () -> Some (Some r)
      | Error m ->
          e.report
            (Option.get (field e k))
            (Printf.sprintf "%s.%s: %s" e.path k m)
            "Write a regex without lookaround or backreferences; escape backslashes for JSON.";
          None)
  | _ -> Some None

(* The one thing an entry matches: exactly one of the named keys, nonblank. *)
let one e keys =
  let set =
    List.filter_map
      (fun k -> match text e k with Some s when String.trim s <> "" -> Some (k, s) | _ -> None)
      keys
  in
  let names = String.concat " or " keys in
  match set with
  | [ one ] -> Some one
  | [] when List.exists (mistyped e) keys -> None
  | [] ->
      e.report e.obj
        (Printf.sprintf "%s has no %s." e.path names)
        (Printf.sprintf "Set exactly one nonblank %s." names);
      None
  | _ ->
      e.report e.obj
        (Printf.sprintf "%s sets %s together." e.path (String.concat " and " (List.map fst set)))
        (Printf.sprintf "Keep one of %s: an entry matches one thing." names);
      None

let entries (cfg : C.t) key f =
  match C.get cfg [ key ] with
  | None | Some { value = Null; _ } -> []
  | Some { value = Array items; _ } ->
      List.concat (List.mapi (fun k (obj : C.t) -> f (Printf.sprintf "%s[%d]" key k) obj) items)
  | Some v -> f key v

let read (cfg : C.t) =
  let findings = ref [] in
  let report (where : C.t) m fix =
    findings := Rule.report R.config ~at:(at where) m ~fix :: !findings
  in
  let with_entry path (obj : C.t) f =
    match obj.value with
    | Object _ -> f { path; obj; report; texts = Hashtbl.create 8 }
    | _ ->
        report obj (path ^ " is not an object.")
          "Write each entry as an object, as docs/config.md shows.";
        []
  in
  let bans =
    entries cfg "copyBans" (fun path obj ->
        with_entry path obj (fun e ->
            known e [ "phrase"; "regex"; "selector"; "severity"; "hint" ];
            let what = one e [ "phrase"; "regex" ] in
            let re = regex e "regex" and scope = selector e and error = severity e in
            match (what, re, scope, error) with
            | Some (k, v), Some _, Ok scope, Some error ->
                let ban =
                  if k = "phrase" then { Lfm_check.Copy_engine.phrase = String.trim v; regex = "" }
                  else { phrase = ""; regex = v }
                in
                [
                  {
                    Lfm_check.Page.ban;
                    scope;
                    error;
                    hint = Option.value ~default:"" (text e "hint");
                  };
                ]
            | _ -> []))
  in
  let requires =
    entries cfg "copyRequires" (fun path obj ->
        with_entry path obj (fun e ->
            known e
              [
                "phrase";
                "regex";
                "snippet";
                "scope";
                "before";
                "exactly";
                "min";
                "max";
                "selector";
                "severity";
                "hint";
              ];
            let html =
              match field e "scope" with
              | None | Some { value = String "copy"; _ } -> Some false
              | Some { value = String "html"; _ } -> Some true
              | Some v ->
                  report v
                    (path ^ ".scope is neither copy nor html.")
                    "Use \"copy\" for the page's visible text or \"html\" for its markup.";
                  None
            in
            let what = one e [ "phrase"; "regex"; "snippet" ] in
            let re = regex e "regex" and in_scope = selector e and error = severity e in
            let exactly = count e "exactly" and min = count e "min" and max = count e "max" in
            let ok = ref true in
            let fail (where : C.t) m fix =
              ok := false;
              report where m fix
            in
            (match (html, what) with
            | Some false, Some ("snippet", _) ->
                fail
                  (Option.get (field e "snippet"))
                  (path ^ ".snippet needs \"scope\": \"html\".")
                  "A snippet is raw markup: set scope to html, or use phrase for visible text."
            | _ -> ());
            let before =
              match (text e "before", html) with
              | None, _ -> None
              | Some b, Some true ->
                  let tag = String.lowercase_ascii (String.trim b) in
                  if tag = "</body>" || tag = "</head>" then Some tag
                  else begin
                    fail
                      (Option.get (field e "before"))
                      (path ^ ".before is neither </body> nor </head>.")
                      "Count before \"</body>\" or \"</head>\", or leave before out for the whole \
                       page.";
                    None
                  end
              | Some _, _ ->
                  fail
                    (Option.get (field e "before"))
                    (path ^ ".before needs \"scope\": \"html\".")
                    "Set scope to html, or leave before out: visible copy has no tags.";
                  None
            in
            (match (in_scope, html) with
            | Ok (Some _), Some true ->
                fail
                  (Option.get (field e "selector"))
                  (path ^ ".selector applies to copy only.")
                  "Leave selector out for html scope; use before to limit where markup counts."
            | _ -> ());
            (match (exactly, min, max) with
            | Ok (Some _), Ok (Some _), _ | Ok (Some _), _, Ok (Some _) ->
                fail e.obj
                  (path ^ " sets exactly together with min or max.")
                  "Keep exactly for one count, or min and max for a range."
            | _, Ok lo, Ok (Some hi) when hi < Option.value ~default:1 lo ->
                fail
                  (Option.get (field e "max"))
                  (Printf.sprintf "%s.max is %d, below its minimum of %d." path hi
                     (Option.value ~default:1 lo))
                  "Raise max to at least min."
            | _ -> ());
            match (html, what, re, in_scope, error, exactly, min, max) with
            | Some html, Some (k, v), Some _, Ok in_scope, Some error, Ok exactly, Ok min, Ok max
              when !ok ->
                (* Validated above: what the type below cannot hold was reported. *)
                let target : Lfm_check.Page.target =
                  if html then
                    Markup
                      {
                        what =
                          (match k with
                          | "regex" -> `Regex v
                          | "snippet" -> `Snippet v
                          | _ -> `Phrase v);
                        before =
                          (match before with
                          | Some "</head>" -> Some `Head
                          | Some _ -> Some `Body
                          | None -> None);
                      }
                  else
                    Copy { what = (if k = "regex" then `Regex v else `Phrase v); scope = in_scope }
                in
                let count : Lfm_check.Page.count =
                  match exactly with
                  | Some e -> Exactly e
                  | None -> Range { min = Option.value ~default:1 min; max }
                in
                [
                  {
                    Lfm_check.Page.target;
                    count;
                    error;
                    hint = Option.value ~default:"" (text e "hint");
                  };
                ]
            | _ -> []))
  in
  let allow =
    entries cfg "copyAllow" (fun path obj ->
        with_entry path obj (fun e ->
            known e [ "rule"; "phrase"; "reason" ];
            let rule =
              match (text e "rule", field e "rule") with
              | Some r, _ when List.mem r R.allowable -> Some r
              | Some r, Some v ->
                  report v
                    (Printf.sprintf "%s.rule %s is not a copy rule copyAllow can exempt." path
                       (Text.quote r))
                    (match Fuzzy.closest r R.allowable with
                    | Some near -> Printf.sprintf "Did you mean %s?" (Text.quote near)
                    | None -> "Name one of the copy engine's rules, such as \"copy.superlative\".");
                  None
              | None, Some _ -> None
              | _ ->
                  report e.obj (path ^ " has no rule.")
                    "Name the copy rule it exempts, such as \"copy.superlative\".";
                  None
            in
            let reason =
              match text e "reason" with
              | Some r when String.trim r <> "" -> true
              | _ when mistyped e "reason" -> false
              | _ ->
                  report e.obj (path ^ " has no reason.")
                    "Say why this exception is right, such as \"Registered name\".";
                  false
            in
            match rule with
            | Some rule when reason ->
                [
                  {
                    Lfm_check.Copy_engine.rule;
                    phrase = String.trim (Option.value ~default:"" (text e "phrase"));
                  };
                ]
            | _ -> []))
  in
  ({ Lfm_check.Page.allow; bans; requires }, List.rev !findings)

(* ── Tests ── *)

let%fixture read_json s =
  match C.parse ~file:"lfm.json" s with Ok c -> read c | Error _ -> (Lfm_check.Page.no_copy, [])

let%fixture messages s = List.map (fun (d : Diagnostic.t) -> d.message) (snd (read_json s))

let%test "valid entries are read" =
  let copy, findings =
    read_json
      {|{"copyBans":[{"phrase":" hidden gem ","severity":"error","hint":"Name the place."},{"regex":"\\btraum\\p{L}*","selector":".cta","severity":"warning"}],
         "copyRequires":[{"snippet":"beacon.min.js","scope":"html","before":"</body>","exactly":1,"severity":"error"},{"phrase":"Privacy","min":1,"max":2,"severity":"warning"}],
         "copyAllow":[{"rule":"copy.superlative","phrase":"Traumhaft Hotel","reason":"Registered name"}]}|}
  in
  findings = []
  && List.length copy.bans = 2
  && (List.hd copy.bans).ban.phrase = "hidden gem"
  && List.length copy.requires = 2
  && (match copy.requires with
    | [
     {
       target = Markup { what = `Snippet "beacon.min.js"; before = Some `Body };
       count = Exactly 1;
       error = true;
       _;
     };
     {
       target = Copy { what = `Phrase "Privacy"; scope = None };
       count = Range { min = 1; max = Some 2 };
       error = false;
       _;
     };
    ] ->
        true
    | _ -> false)
  && copy.allow = [ { rule = "copy.superlative"; phrase = "Traumhaft Hotel" } ]

let%test "every mistake is named at its key, and the entry is left out" =
  let has s part = List.exists (fun m -> Text.contains m part) (messages s) in
  has {|{"copyBans":[{"phrase":"a","regex":"b","severity":"error"}]}|}
    "sets phrase and regex together"
  && has {|{"copyBans":[{"phrase":"a"}]}|} "has no severity"
  && has {|{"copyBans":[{"phrase":"a","severity":"fatal"}]}|} "neither error nor warning"
  && has {|{"copyBans":[{"regex":"(?=x)","severity":"error"}]}|} "copyBans[0].regex"
  && has {|{"copyBans":[{"phrase":"a","selector":"p:hover","severity":"error"}]}|}
       "copyBans[0].selector"
  && has {|{"copyBans":[{"phrase":"a","severity":"error","hnit":"x"}]}|} "Did you mean" = false
  && List.exists
       (fun d -> Text.contains d "\"hint\"")
       (List.map
          (fun (d : Diagnostic.t) -> d.fix)
          (snd (read_json {|{"copyBans":[{"phrase":"a","severity":"error","hnit":"x"}]}|})))
  && has {|{"copyRequires":[{"snippet":"x","severity":"error"}]}|} "needs \"scope\": \"html\""
  && has {|{"copyRequires":[{"phrase":"x","exactly":1,"min":1,"severity":"error"}]}|}
       "exactly together"
  && has {|{"copyRequires":[{"phrase":"x","min":3,"max":2,"severity":"error"}]}|}
       "below its minimum"
  && has {|{"copyRequires":[{"phrase":"x","scope":"html","before":"</p>","severity":"error"}]}|}
       "neither </body>"
  && has {|{"copyAllow":[{"rule":"copy.superlativ","reason":"x"}]}|} "not a copy rule"
  && has {|{"copyAllow":[{"rule":"copy.superlative"}]}|} "has no reason"
  && fst (read_json {|{"copyBans":[{"phrase":"a"}],"copyAllow":[{"rule":"copy.hype"}]}|})
     = Lfm_check.Page.no_copy

let%test "a mistyped field is one finding, not three" =
  messages {|{"copyBans":[{"regex":5,"severity":"error"}]}|}
  = [ "copyBans[0].regex is not a string." ]
  && messages {|{"copyAllow":[{"rule":5,"reason":"x"}]}|} = [ "copyAllow[0].rule is not a string." ]
  && messages {|{"copyAllow":[{"rule":"copy.hype","reason":[]}]}|}
     = [ "copyAllow[0].reason is not a string." ]
