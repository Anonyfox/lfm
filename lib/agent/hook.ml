(* The hook a harness runs after a tool and at the end of a turn (section 8). It finds the site the
   tool touched, asks the running dev for the verdict of its sources and tells the
   agent only what changed since this session last looked: nothing, a tick, or the new findings with
   their fixes. At the end of a turn, a site this session touched that has errors blocks it, once per
   verdict. Plain text, about 600 characters at most. *)
open Lfm_base
module D = Lfm_site.Discover

(* ── What the payload says ── *)

let field path (j : Json.t) =
  List.fold_left
    (fun acc k -> match acc with Some (`Assoc l) -> List.assoc_opt k l | _ -> None)
    (Some j) path

let str path j = match field path j with Some (`String s) when s <> "" -> Some s | _ -> None

(* The file the tool wrote, where the payload names one. *)
let edited j =
  List.find_map
    (fun p -> str p j)
    [
      [ "tool_input"; "file_path" ];
      [ "tool_input"; "path" ];
      [ "tool_input"; "notebook_path" ];
      [ "tool_input"; "absolute_path" ];
      [ "filePath" ];
      [ "file_path" ];
    ]

let session j =
  Option.value ~default:"default"
    (List.find_map
       (fun p -> str p j)
       [ [ "session_id" ]; [ "conversation_id" ]; [ "taskId" ]; [ "thread_id" ] ])

let cwd j =
  match str [ "cwd" ] j with
  | Some d -> d
  | None -> (
      (* Cursor's CLI says workspace_roots, its editor workspaceRoots. *)
      match List.find_map (fun k -> field [ k ] j) [ "workspace_roots"; "workspaceRoots" ] with
      | Some (`List (`String d :: _)) -> d
      | _ -> Sys.getcwd ())

(* ── The site ── *)

(* The folder of the site above a folder: the nearest lfm-root.json, else the page's own lfm.json. *)
let root_of dir =
  let dir = Fs.absolute dir in
  let rec up d f =
    if f d then Some d
    else
      let p = Filename.dirname d in
      if p = d then None else up p f
  in
  let has name d = Sys.file_exists (Filename.concat d name) in
  let root =
    match up dir (has "lfm-root.json") with Some r -> Some r | None -> up dir (has "lfm.json")
  in
  Option.map (fun r -> try Unix.realpath r with Unix.Unix_error _ -> r) root

let start_dir file cwd =
  let abs f = if Filename.is_relative f then Filename.concat cwd f else f in
  match file with
  | Some f ->
      let f = abs f in
      if Sys.file_exists f && Sys.is_directory f then f else Filename.dirname f
  | None -> cwd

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
  let safe =
    String.map (fun c -> if Text.is_space c || c = '/' || c = '\\' then '_' else c) session
  in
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

(* The sites a session touched, for the gate at the end of its turn. *)
let lease harness session = harness ^ "-" ^ Digest.to_hex (Digest.string session)
let sessions_file harness session = State.shared ("sessions/" ^ lease harness session)

let touched harness session =
  match Fs.read (sessions_file harness session) with
  | Some t ->
      (* In the order first touched, each once. *)
      List.fold_left
        (fun acc r -> if r = "" || List.mem r acc then acc else acc @ [ r ])
        [] (String.split_on_char '\n' t)
  | None -> []

(* Appended in one write, so parallel hooks of one session (a batch of tool calls) never drop each
   other's site; [touched] reads each once. Sessions and what they saw go after a week. *)
let week = 7. *. 86400.

let touch harness session root =
  if not (List.mem root (touched harness session)) then begin
    let file = sessions_file harness session in
    (try
       Fs.mkdir_p (Filename.dirname file);
       Out_channel.with_open_gen [ Open_append; Open_creat; Open_binary ] 0o644 file (fun oc ->
           output_string oc (root ^ "\n"))
     with Sys_error _ | Unix.Unix_error _ -> ());
    State.sweep (Filename.dirname file) ~older_than:week;
    State.sweep (Filename.concat (State.dir root) "cursors") ~older_than:week
  end

(* ── The text ── *)

let key = Diagnostic.key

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

let cap s = if String.length s <= 600 then s else Utf8.sub s 0 597 ^ "…"
let plural = Lfm_base.Human.plural

(* What changed since the cursor, as text; "" when nothing did. Besides the findings: where the
   research stands when its numbers moved, and the next step when it changed (section 8). *)
let feedback ~root ~name ~(cursor : cursor option) (v : Verdict.t) =
  let seen = match cursor with Some c -> c.seen | None -> [] in
  let keys = List.map key v.findings in
  if Option.map (fun (c : cursor) -> c.digest) cursor = Some v.digest then ""
  else
    let errors = List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) v.findings in
    let ms = Printf.sprintf "%.0f ms" v.ms in
    match errors with
    | first :: rest ->
        cap
          (finding root first
          ^
          if rest = [] then ""
          else
            Printf.sprintf "\n+%s \xc2\xb7 lfm compile shows all"
              (plural (List.length rest) "more error"))
    | [] ->
        let fresh = List.filter (fun d -> not (List.mem (key d) seen)) v.findings in
        let fixed = List.length (List.filter (fun k -> not (List.mem k keys)) seen) in
        let head =
          if fresh = [] && fixed = 0 then Printf.sprintf "lfm \xe2\x9c\x93 %s \xc2\xb7 %s" name ms
          else
            Printf.sprintf "lfm %s \xc2\xb7 0 errors \xc2\xb7 %s (fixed %d, new %d) \xc2\xb7 %s"
              name
              (plural (List.length v.findings) "warning")
              fixed (List.length fresh) ms
        in
        let was f = match cursor with Some c -> f c | None -> "" in
        let progress =
          if v.progress <> "" && v.progress <> was (fun c -> c.progress) then [ v.progress ] else []
        in
        let next = if v.next <> was (fun c -> c.next) then [ "next  " ^ v.next ] else [] in
        let first_new = match fresh with d :: _ -> [ finding root d ] | [] -> [] in
        (* The step and the progress first: the cap may cut the finding's fix, never the direction. *)
        cap (String.concat "\n" ((head :: progress) @ next @ first_new))

(* ── The answer log ── *)

(* Every answer the hook gives at a site, silence included, so a session can be followed afterwards:
   answers.jsonl in the site's state directory. *)
let log root ~(harness : Harness.t) ~session ~event ~tool ~t0 text =
  try
    State.append root "answers.jsonl"
      (Json.to_string
         (`Assoc
            [
              ("time", `Float (Unix.gettimeofday ()));
              ("harness", `String harness.id);
              ("session", `String session);
              ("event", `String event);
              ("tool", match tool with Some t -> `String t | None -> `Null);
              ("ms", `Float ((Unix.gettimeofday () -. t0) *. 1000.));
              ("answer", `String text);
            ]))
  with Sys_error _ | Unix.Unix_error _ -> ()

(* ── The two events ── *)

(* The verdict of the site at [root]. A site lfm cannot read as a site (a file where only pages
   belong, a page without its template) has nothing to compile: its verdict is those findings, under
   a digest of them, so it is told once and gates the end of the turn like any error. *)
let after_tool ~verdict ~(harness : Harness.t) ~t0 json =
  let file = Option.map (Fs.absolute ~cwd:(cwd json)) (edited json) in
  match root_of (start_dir file (cwd json)) with
  | None -> ""
  | Some root ->
      let s = session json in
      let cf = cursor_file root harness.id s in
      let cursor = read_cursor cf in
      touch harness.id s root;
      let text =
        match verdict root file with
        | Ok (name, (v : Verdict.t)) ->
            write_cursor cf
              {
                digest = v.digest;
                seen = List.map key v.findings;
                blocked = (match cursor with Some c -> c.blocked | None -> "");
                next = v.next;
                progress = v.progress;
              };
            feedback ~root ~name ~cursor v
        | Error why ->
            (* The cursor stays: what this tool changed is told with the next one. *)
            Printf.sprintf
              "lfm %s · not checked: %s The next tool's answer includes this change; lfm agent \
               wait shows the verdict."
              (place root None file) why
      in
      log root ~harness ~session:s ~event:"tool" ~tool:(str [ "tool_name" ] json) ~t0 text;
      text

(* At the end of a turn: the first touched site with errors, once per verdict. *)
let at_stop ~verdict ~(harness : Harness.t) ~t0 json =
  let s = session json in
  let block =
    List.find_map
      (fun root ->
        match verdict root None with
        | Error _ -> None
        | Ok (name, (v : Verdict.t)) ->
            let cf = cursor_file root harness.id s in
            let cursor = read_cursor cf in
            let blocked = match cursor with Some c -> c.blocked | None -> "" in
            if (Verdict.errors v = 0 && v.unfinished = "") || blocked = v.digest then None
            else (
              write_cursor cf
                {
                  digest = v.digest;
                  seen = List.map key v.findings;
                  blocked = v.digest;
                  next = v.next;
                  progress = v.progress;
                };
              if Verdict.errors v > 0 then
                let first =
                  List.find (fun (d : Diagnostic.t) -> d.severity = Severity.Error) v.findings
                in
                Some
                  (cap
                     (Printf.sprintf
                        "%s has %s: %s %s %s Fix it before finishing; lfm compile shows all." name
                        (plural (Verdict.errors v) "error")
                        (Rule_id.to_string first.rule) (where root first) first.message))
              else
                (* No errors, but a page short of built: done is the deploy step, not a clean report. *)
                Some
                  (cap
                     (Printf.sprintf
                        "%s is still in the %s phase, so it is not done. next  %s. Continue with \
                         it; if only the user can unblock it, say what they need to decide and \
                         finish."
                        name v.unfinished v.next))))
      (touched harness.id s)
  in
  List.iter
    (fun root ->
      log root ~harness ~session:s ~event:"stop" ~tool:None ~t0 (Option.value block ~default:""))
    (touched harness.id s);
  block

(* Cursor runs its own hooks and Claude Code's user hooks, from whichever files it read when the
   session started. With lfm in both, two hooks answer the same tool call; which of them Cursor
   loaded is unknowable from here. The first to claim the call answers, the other stays silent: a
   claim is a file created exclusively, named after the call (Cursor's tool_use_id, or the turn for
   its stop). Claims older than an hour are swept now and then. *)
let claimed json ~stop =
  match str [ "cursor_version" ] json with
  | None -> false
  | Some _ -> (
      let call =
        if stop then Option.map (fun g -> "stop " ^ g) (str [ "generation_id" ] json)
        else str [ "tool_use_id" ] json
      in
      match call with
      | None -> false
      | Some call -> (
          let dir = State.shared "claims" in
          let file =
            Filename.concat dir (Digest.to_hex (Digest.string (session json ^ "\000" ^ call)))
          in
          match
            Fs.mkdir_p dir;
            Unix.openfile file [ Unix.O_CREAT; Unix.O_EXCL; Unix.O_WRONLY; Unix.O_CLOEXEC ] 0o644
          with
          | fd ->
              Unix.close fd;
              State.sweep dir ~older_than:3600.;
              false
          | exception Unix.Unix_error (Unix.EEXIST, _, _) -> true
          | exception Unix.Unix_error _ -> false))

(* How long a hook waits for another compile of its site (lfm dev, a parallel tool's hook): well
   inside the harness's own timeout ({!Harness.timeout}), so the hook always answers itself and is
   never killed mid-compile. *)
let wait = 0.6 *. float_of_int Harness.timeout
let marker key = State.shared ("sessions/" ^ key ^ ".open")

let lifecycle json =
  match
    List.find_map
      (fun k -> str [ k ] json)
      [ "hook_event_name"; "hookEventName"; "event_name"; "event" ]
  with
  | Some ("SessionStart" | "sessionStart" | "TaskStart" | "TaskResume") -> `Start
  | Some ("SessionEnd" | "sessionEnd" | "TaskCancel" | "TaskComplete") -> `End
  | _ when field [ "taskStart" ] json <> None || field [ "taskResume" ] json <> None -> `Start
  | _ when field [ "taskComplete" ] json <> None || field [ "taskCancel" ] json <> None -> `End
  | _ -> `Tool

let local ~par ~wait ~borrowed root file =
  Result.map (fun (p, v, _) -> (place root p file, v)) (Service.judge ~par ~wait ~borrowed root)

let ask ~par ~deadline ~harness ~session root file =
  let key = lease harness session in
  let lease = if Sys.file_exists (marker key) then Some key else None in
  let fallback borrowed () =
    local ~par ~wait:(max 0. (deadline -. Unix.gettimeofday ())) ~borrowed root file
  in
  let notice why =
    let path = cursor_file root harness session ^ ".notice" in
    if Fs.read path = Some why then ""
    else (
      Fs.write_atomic path why;
      "lfm dev " ^ why ^ " · checking the whole site in this hook")
  in
  match
    Rpc.ask ~deadline ~fallback:(fallback true) root (Rpc.request ?lease ?file (Check Hook))
  with
  | `Answer (answer, started) ->
      let note = match started with Some url -> "lfm dev started · preview " ^ url | None -> "" in
      (note, Ok (answer.place, answer.verdict))
  | `Fallback r -> (notice "is running another build in a terminal", r)
  | `Unavailable why -> (notice ("unavailable: " ^ why), fallback false ())
  | `Timeout -> ("", Error "The compile is still running.")

let answer ~ask ~(harness : Harness.t) ~stop ~input =
  let t0 = Unix.gettimeofday () in
  let json = match Json.of_string input with Ok j -> j | Error _ -> `Assoc [] in
  let s = session json in
  let key = lease harness.id s in
  let note = ref "" in
  let verdict root file =
    let n, r = ask ~t0 ~harness:harness.id ~session:s root file in
    note := n;
    r
  in
  try
    match lifecycle json with
    | `Start ->
        Fs.write_atomic (marker key) "";
        harness.render_feedback ~text:""
    | `End ->
        (try Sys.remove (marker key) with Sys_error _ -> ());
        List.iter
          (fun root -> ignore (Rpc.call ~timeout:0.5 root (Rpc.request ~lease:key End)))
          (touched harness.id s);
        harness.render_feedback ~text:""
    | `Tool ->
        if claimed json ~stop then ""
        else if stop then
          match (at_stop ~verdict ~harness ~t0 json, harness.render_block) with
          | Some reason, Some block -> block ~reason
          | _ -> ""
        else
          let text = after_tool ~verdict ~harness ~t0 json in
          harness.render_feedback
            ~text:(String.concat "\n" (List.filter (( <> ) "") [ !note; text ]))
  with _ -> ""

let run ?(par = Lfm_par.sequential) ?(wait = wait) ~harness ~stop ~input () =
  answer ~ask:(fun ~t0 -> ask ~par ~deadline:(t0 +. wait)) ~harness ~stop ~input

(* The inline harness exercises the fallback in isolation. Real launches are covered by
   the process bench, which always stops the server. *)
let%fixture test_run ?(wait = wait) ~harness ~stop ~input () =
  answer
    ~ask:(fun ~t0:_ ~harness:_ ~session:_ root file ->
      ("", local ~par:Lfm_par.sequential ~wait ~borrowed:false root file))
    ~harness ~stop ~input

let%test
    "after a tool: a tick, then silence, then the new error; at the end of the turn a block, once \
     [budget 1500ms: four compiles]" =
  Testsite.with_state @@ fun d ->
  let root = Testsite.site d in
  let page h1 = Testsite.write root "index/page.html" (Testsite.page ~h1 ()) in
  let harness = Option.get (Registry.find "claude") in
  let payload =
    Printf.sprintf {|{"session_id":"s1","cwd":%s,"tool_input":{"file_path":%s}}|}
      (Harness.json_string d)
      (Harness.json_string (Filename.concat root "index/page.html"))
  in
  let hook ?(stop = false) () = test_run ~harness ~stop ~input:payload () in
  let first = hook () in
  let second = hook () in
  page "{{ page.nope }}";
  let third = hook () in
  let block = hook ~stop:true () in
  let again = hook ~stop:true () in
  Text.contains first "lfm" && second = ""
  (* The first answer of a session gives the step and the research's progress, once. *)
  && Text.contains first "next  collect real buyer voices"
  && Text.contains first "research 0/60 voices"
  && Text.contains third "template.bindings"
  && Text.contains third "page.nope"
  && Text.contains block "\"decision\":\"block\""
  && again = ""
  (* Every answer is in the log, silence and the stop gate included. *)
  &&
  match Fs.read (State.file root "answers.jsonl") with
  | Some log -> List.length (List.filter (( <> ) "") (String.split_on_char '\n' log)) = 5
  | None -> false

let%test
    "a clean page short of built: the turn's end blocked once with its phase [budget 500ms: a \
     compile]" =
  Testsite.with_state @@ fun d ->
  let root = Testsite.site d in
  let harness = Option.get (Registry.find "codex") in
  let payload = Printf.sprintf {|{"session_id":"s5","cwd":%s}|} (Harness.json_string root) in
  let tool = test_run ~harness ~stop:false ~input:payload () in
  let block = test_run ~harness ~stop:true ~input:payload () in
  let again = test_run ~harness ~stop:true ~input:payload () in
  Text.contains tool "0 errors"
  && Text.contains block "still in the research phase"
  && Text.contains block "collect real buyer voices"
  && again = ""

let%test "a site locked past the hook's wait: told it was not checked, then told on the next tool" =
  Testsite.with_state @@ fun d ->
  let root = Testsite.site ~template:"<h1>{{ page.nope }}</h1>" d in
  let harness = Option.get (Registry.find "claude") in
  let payload = Printf.sprintf {|{"session_id":"s2","cwd":%s}|} (Harness.json_string root) in
  let busy =
    Lfm_compile.Lock.with_lock ~root (fun () ->
        test_run ~wait:0.01 ~harness ~stop:false ~input:payload ())
  in
  let next = test_run ~harness ~stop:false ~input:payload () in
  (match busy with Ok t -> Text.contains t "not checked" | Error _ -> false)
  && Text.contains next "page.nope"

let%test "a site lfm cannot read as a site: its structure told once, and the turn's end blocked" =
  Testsite.with_state @@ fun d ->
  let root = Filename.concat d "site" in
  Testsite.write root "lfm-root.json" Testsite.root_json;
  (* A page's template in a folder with no lfm.json: the page's config was deleted. *)
  Testsite.write root "pricing/page.html" "<h1>Pricing</h1>";
  let harness = Option.get (Registry.find "cursor") in
  let payload =
    Printf.sprintf {|{"conversation_id":"c3","workspace_roots":[%s]}|} (Harness.json_string root)
  in
  let hook ?(stop = false) () = test_run ~harness ~stop ~input:payload () in
  let first = hook () in
  let again = hook () in
  let block = hook ~stop:true () in
  Text.contains first "site.structure"
  && Text.contains first "pricing/page.html"
  && again = ""
  && Text.contains block "followup_message"
  && Text.contains block "site.structure"

let%test
    "inside Cursor, lfm's Claude Code hook and its Cursor hook answer one tool call once [budget \
     300ms: a compile]" =
  Testsite.with_state @@ fun d ->
  let root = Testsite.site ~template:"<h1>{{ page.nope }}</h1>" d in
  let claude = Option.get (Registry.find "claude")
  and cursor = Option.get (Registry.find "cursor") in
  let payload call =
    Printf.sprintf
      {|{"conversation_id":"c9","tool_use_id":"%s","cursor_version":"1","workspace_roots":[%s]}|}
      call (Harness.json_string root)
  in
  let first = test_run ~harness:claude ~stop:false ~input:(payload "t1") () in
  let second = test_run ~harness:cursor ~stop:false ~input:(payload "t1") () in
  (* Outside Cursor nothing is claimed: Claude Code alone runs its hook. *)
  let plain =
    test_run ~harness:claude ~stop:false
      ~input:(Printf.sprintf {|{"session_id":"s9","cwd":%s}|} (Harness.json_string root))
      ()
  in
  Text.contains first "page.nope" && second = "" && Text.contains plain "page.nope"

let%test "session events are silent and keep only their own session open" =
  Testsite.with_state @@ fun _ ->
  let open_ id key = Sys.file_exists (marker (lease id key)) in
  let send id input =
    let harness = Option.get (Registry.find id) in
    test_run ~harness ~stop:false ~input () = harness.render_feedback ~text:""
  in
  send "claude" {|{"session_id":"x","hook_event_name":"SessionStart"}|}
  && open_ "claude" "x"
  && (not (open_ "claude" "y"))
  && send "cline" {|{"taskId":"x","taskResume":{}}|}
  && send "claude" {|{"session_id":"x","hook_event_name":"SessionEnd"}|}
  && (not (open_ "claude" "x"))
  && open_ "cline" "x"
  && send "cline" {|{"taskId":"x","taskComplete":{}}|}
  && not (open_ "cline" "x")
