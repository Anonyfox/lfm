(* The hook a harness runs after a tool and at the end of a turn (section 8). It finds the site the
   tool touched, asks the running dev for its part of the verdict and tells the
   agent only what changed since this session last looked: nothing, a tick, or the new findings with
   their fixes. At the end of a turn, unfinished work or errors this session owns block it once per
   verdict. Plain text, about 600 characters at most. *)
open Lfm_base
open Tool

let root_of = Tool.root_of

(* The sites a session touched, for the gate at the end of its turn. *)
let sessions_file harness session = State.shared ("sessions/" ^ lease harness session)

let touched harness session =
  State.guard ~default:[] @@ fun () ->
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
  State.guard ~default:() @@ fun () ->
  if not (List.mem root (touched harness session)) then begin
    let file = sessions_file harness session in
    Fs.mkdir_p (Filename.dirname file);
    State.append_line file root;
    State.sweep (Filename.dirname file) ~older_than:week;
    State.sweep ~root (Filename.concat (State.dir root) "cursors") ~older_than:week
  end

(* ── The answer log ── *)

(* Every answer the hook gives at a site, silence included, so a session can be followed afterwards:
   answers.jsonl in the site's state directory. *)
let log root ~(harness : Harness.t) ~session ~live ~event ~tool ~t0 text =
  State.append root "answers.jsonl"
    (Json.to_string
       (`Assoc
          [
            ("time", `Float (Unix.gettimeofday ()));
            ("harness", `String harness.id);
            ("session", `String session);
            ("event", `String event);
            ("dev", `Bool live);
            ("tool", match tool with Some t -> `String t | None -> `Null);
            ("ms", `Float ((Unix.gettimeofday () -. t0) *. 1000.));
            ("answer", `String text);
          ]))

(* Cursor runs its own hooks and Claude Code's user hooks, from whichever files it read when the
   session started. With lfm in both, two hooks answer the same tool call; which of them Cursor
   loaded is unknowable from here. The first to claim the call answers, the other stays silent: a
   claim is a file created exclusively, named after the call (Cursor's tool_use_id, or the turn for
   its stop). Claims older than an hour are swept now and then. *)
let claimed json ~stop ~pre =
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
          State.guard ~default:false @@ fun () ->
          let dir = State.shared "claims" in
          let file =
            Filename.concat dir
              (Digest.to_hex
                 (Digest.string (session json ^ (if pre then "\000pre" else "\000") ^ call)))
          in
          match
            Fs.mkdir_p dir;
            Unix.openfile file [ Unix.O_CREAT; Unix.O_EXCL; Unix.O_WRONLY; Unix.O_CLOEXEC ] 0o644
          with
          | fd ->
              Unix.close fd;
              State.sweep dir ~older_than:3600.;
              false
          | exception Unix.Unix_error (Unix.EEXIST, _, _) -> true))

(* How long a hook waits for another compile of its site (lfm dev, a parallel tool's hook): well
   inside the harness's own timeout ({!Harness.timeout}), so the hook always answers itself and is
   never killed mid-compile. *)
let wait = float_of_int Harness.timeout -. 5.
let marker key = State.shared ("sessions/" ^ key ^ ".open")

let ask ?par ~sent ~deadline ~harness ~session root (r : Rpc.request) =
  let pre = r.action = Check Pre and stop = r.action = Check Gate in
  let fallback borrowed () =
    if pre then ""
    else
      let run par =
        Fallback.check ~par ~printed:r.printed
          ~wait:(max 0. (deadline -. Unix.gettimeofday ()))
          ~borrowed ~stop ~root ~file:(List.nth_opt r.files 0) ~harness ~session
      in
      match par with Some p -> run p | None -> Lfm_par.run run
  in
  let notice why text =
    let path = Fallback.cursor_file root harness session ^ ".notice" in
    if pre || stop || Fs.read path = Some why then text
    else (
      State.write root path why;
      String.concat "\n"
        (List.filter (( <> ) "")
           [ "lfm dev " ^ why ^ " · checking the whole site without attribution"; text ]))
  in
  match
    Prof.stage "dev request" (fun () -> Rpc.ask ~sent ~deadline ~fallback:(fallback true) root r)
  with
  | `Answer (Feedback text, _) -> (true, text)
  | `Fallback text -> (false, notice "is running another build in a terminal" text)
  | `Unavailable why -> (false, notice ("unavailable: " ^ why) (fallback false ()))
  | `Timeout | `Answer (Report _, _) ->
      ( true,
        if pre then "" else "lfm · not checked yet. The next tool’s answer includes this change." )

let answer ~ask ~(harness : Harness.t) ~pre ~stop ~input =
  let t0 = Unix.gettimeofday () in
  let json = match Json.of_string input with Ok j -> j | Error _ -> `Assoc [] in
  let s = session json in
  let id = if str [ "cursor_version" ] json <> None then "cursor" else harness.id in
  let key = lease id s in
  let pre = pre || lifecycle json = `Pre in
  let files, roots, printed = targets input in
  let one ?(sent = ignore) root =
    let lease =
      if State.guard ~default:false (fun () -> Sys.file_exists (marker key)) then Some key else None
    in
    let query = if pre then Rpc.Pre else if stop then Gate else Hook in
    let files = List.filter (Fs.is_under ~dir:root) files in
    let r = Rpc.request ?lease ~session:key ~call:(call json) ~files ~printed (Check query) in
    let live, text = ask ~sent ~t0 ~harness:id ~session:s root r in
    let text = Feedback.cap text in
    log root ~harness ~session:s ~live
      ~event:(if pre then "pre" else if stop then "stop" else "tool")
      ~tool:(str [ "tool_name" ] json) ~t0 text;
    text
  in
  try
    match lifecycle json with
    | `Start ->
        State.guard ~default:() (fun () -> Fs.write_atomic (marker key) "");
        harness.render_feedback ~text:""
    | `End ->
        State.guard ~default:() (fun () -> State.remove (marker key));
        State.forget key;
        List.iter
          (fun root ->
            ignore (Rpc.call ~timeout:0.5 root (Rpc.request ~lease:key ~session:key End)))
          (touched id s);
        harness.render_feedback ~text:""
    | `Tool | `Pre ->
        if claimed json ~stop ~pre then ""
        else if stop then
          match harness.render_block with
          | None -> ""
          | Some block ->
              List.find_map
                (fun root -> match one root with "" -> None | reason -> Some (block ~reason))
                (touched id s)
              |> Option.value ~default:""
        else
          (* Send every window boundary before waiting for a verdict. The
             rest still runs on a failed connection, only once on a retry. *)
          let rec submit = function
            | [] -> []
            | root :: more ->
                touch id s root;
                let rest = lazy (submit more) in
                let text = one ~sent:(fun () -> ignore (Lazy.force rest)) root in
                text :: Lazy.force rest
          in
          let texts = submit roots in
          if pre then harness.render_feedback ~text:""
          else if roots = [] then ""
          else
            harness.render_feedback
              ~text:(Feedback.cap (String.concat "\n" (List.filter (( <> ) "") texts)))
  with _ -> ""

let run ?(pre = false) ?par ?(wait = wait) ~harness ~stop ~input () =
  answer ~pre ~ask:(fun ~sent ~t0 -> ask ?par ~sent ~deadline:(t0 +. wait)) ~harness ~stop ~input

let%fixture test_run ?(wait = wait) ~harness ~stop ~input () =
  answer ~pre:false
    ~ask:(fun ~sent:_ ~t0:_ ~harness ~session root (r : Rpc.request) ->
      ( false,
        Fallback.check ~printed:r.printed ~par:Lfm_par.sequential ~wait ~borrowed:false ~stop
          ~file:(List.nth_opt r.files 0) ~root ~harness ~session ))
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

let%test "one shell opens and closes the same window at both sites, without claiming exact files" =
  Testsite.with_state @@ fun d ->
  let a = Testsite.site d and b = Testsite.site (Filename.concat d "second project") in
  let harness = Option.get (Registry.find "claude") in
  let calls = ref [] in
  let ask ~sent ~t0:_ ~harness:_ ~session root (r : Rpc.request) =
    sent ();
    calls := (root, session, r.call, r.files, r.action) :: !calls;
    (true, "")
  in
  let tool pre command =
    let input =
      Json.to_string
        (`Assoc
           [
             ("cwd", `String a);
             ("session_id", `String "alice");
             ("tool_use_id", `String "one");
             ("tool_input", `Assoc [ ("command", `String command) ]);
           ])
    in
    ignore (answer ~ask ~harness ~pre ~stop:false ~input)
  in
  let cmd = "echo x >> '../second project/site/index/page.html'" in
  tool true cmd;
  tool false cmd;
  let expected action roots =
    List.map (fun root -> (Unix.realpath root, "alice", "one", [], Rpc.Check action)) roots
  in
  let both =
    List.sort compare !calls = List.sort compare (expected Pre [ a; b ] @ expected Hook [ a; b ])
  in
  calls := [];
  tool true "echo x >> index/page.html";
  both && !calls = expected Pre [ a ]

let%test
    "deleting .lfm mid-session replays current findings and Stop recomputes once [budget 1000ms: \
     three fallback builds]" =
  Testsite.with_state @@ fun d ->
  let root = Testsite.site ~template:(Testsite.page ~h1:"{{ page.now }}" ()) d in
  let harness = Option.get (Registry.find "claude") in
  let input = Printf.sprintf {|{"session_id":"forget","cwd":%s}|} (Harness.json_string root) in
  let check stop = test_run ~harness ~stop ~input () in
  let tool () = Text.contains (check false) "page.now" && check false = "" in
  let gate () = Text.contains (check true) {|"decision":"block"|} && check true = "" in
  let forget () = Fs.rm_rf (Filename.concat root ".lfm") in
  tool () && gate ()
  && (forget ();
      tool () && gate ())
  &&
  (forget ();
   gate ())
