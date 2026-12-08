(* The hook a harness runs after a tool and at the end of a turn (section 8). It finds the site the
   tool touched, takes the verdict of its sources (stored, or compiled now in-process) and tells the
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
[@@ocamlformat "disable"]

(* ── The site ── *)

(* The folder of the site above a folder: the nearest lfm-root.json, else the page's own lfm.json. *)
let root_of dir =
  let rec up d f =
    if f d then Some d
    else
      let p = Filename.dirname d in
      if p = d then None else up p f
  in
  let has name d = Sys.file_exists (Filename.concat d name) in
  match up dir (has "lfm-root.json") with Some r -> Some r | None -> up dir (has "lfm.json")

let project_of dir =
  Option.bind (root_of dir) (fun t ->
      match D.discover Lfm_compile.Project.fs t with Ok p -> Some p | Error _ -> None)

let start_dir file cwd =
  let abs f = if Filename.is_relative f then Filename.concat cwd f else f in
  match file with
  | Some f -> let f = abs f in if Sys.file_exists f && Sys.is_directory f then f else Filename.dirname f
  | None -> cwd
[@@ocamlformat "disable"]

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
let sessions_file harness session =
  State.shared (Printf.sprintf "sessions/%s-%s" harness (Digest.to_hex (Digest.string session)))

let touched harness session =
  match Fs.read (sessions_file harness session) with
  | Some t -> List.filter (( <> ) "") (String.split_on_char '\n' t)
  | None -> []

let touch harness session root =
  let all = touched harness session in
  if not (List.mem root all) then (try Fs.write_atomic (sessions_file harness session) (String.concat "\n" (all @ [ root ]) ^ "\n") with Sys_error _ | Unix.Unix_error _ -> ())
[@@ocamlformat "disable"]

(* ── The text ── *)

let key (d : Diagnostic.t) =
  Printf.sprintf "%s|%s|%s" (Rule_id.to_string d.rule)
    (match d.location with
    | Some { file; at = Some p } -> Printf.sprintf "%s:%d" file p.line
    | Some { file; at = None } -> file
    | None -> "")
    d.message

(* A path relative to the site, however its folder is spelled (through a symlink or not). *)
let relative root file =
  let real = try Unix.realpath root with Unix.Unix_error _ -> root in
  if Fs.is_under ~dir:root file then Fs.relative ~base:root file
  else if Fs.is_under ~dir:real file then Fs.relative ~base:real file
  else file

let where root (d : Diagnostic.t) =
  match d.location with
  | Some { file; at } -> (
      let f = relative root file in
      match at with Some p -> Printf.sprintf "%s:%d" f p.line | None -> f)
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
let plural n w = Printf.sprintf "%d %s%s" n w (if n = 1 then "" else "s")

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
          ^ if rest = [] then "" else Printf.sprintf "\n+%s \xc2\xb7 lfm compile shows all" (plural (List.length rest) "more error"))
    | [] ->
        let fresh = List.filter (fun d -> not (List.mem (key d) seen)) v.findings in
        let fixed = List.length (List.filter (fun k -> not (List.mem k keys)) seen) in
        let head =
          if fresh = [] && fixed = 0 then Printf.sprintf "lfm \xe2\x9c\x93 %s \xc2\xb7 %s" name ms
          else
            Printf.sprintf "lfm %s \xc2\xb7 0 errors \xc2\xb7 %s (fixed %d, new %d) \xc2\xb7 %s" name
              (plural (List.length v.findings) "warning") fixed (List.length fresh) ms
        in
        let was f = match cursor with Some c -> f c | None -> "" in
        let progress = if v.progress <> "" && v.progress <> was (fun c -> c.progress) then [ v.progress ] else [] in
        let next = if v.next <> was (fun c -> c.next) then [ "next  " ^ v.next ] else [] in
        let first_new = match fresh with d :: _ -> [ finding root d ] | [] -> [] in
        (* The step and the progress first: the cap may cut the finding's fix, never the direction. *)
        cap (String.concat "\n" ((head :: progress) @ next @ first_new))
[@@ocamlformat "disable"]

(* ── The answer log ── *)

(* Every answer the hook gives at a site, silence included, so a session can be followed afterwards:
   answers.jsonl in the site's state directory. *)
let log root ~(harness : Harness.t) ~session ~event ~tool ~t0 text =
  try
    State.append root "answers.jsonl"
      (Json.to_string
         (`Assoc
            [ ("time", `Float (Unix.gettimeofday ())); ("harness", `String harness.id);
              ("session", `String session); ("event", `String event);
              ("tool", match tool with Some t -> `String t | None -> `Null);
              ("ms", `Float ((Unix.gettimeofday () -. t0) *. 1000.)); ("answer", `String text) ]))
  with Sys_error _ | Unix.Unix_error _ -> ()
[@@ocamlformat "disable"]

(* ── The two events ── *)

(* The verdict of the site at [root]. A site lfm cannot read as a site (a file where only pages
   belong, a page without its template) has nothing to compile: its verdict is those findings, under
   a digest of them, so it is told once and gates the end of the turn like any error. *)
let judge ~verdict root =
  match D.discover Lfm_compile.Project.fs root with
  | Ok project -> Result.map (fun (v, _) -> (Some project, v)) (verdict project)
  | Error ds ->
      Ok
        ( None,
          {
            Verdict.digest =
              "structure-" ^ Digest.to_hex (Digest.string (String.concat "\n" (List.map key ds)));
            pages = 0;
            ms = 0.;
            findings = ds;
            published = false;
            time = Unix.gettimeofday ();
            next = "fix the first error above and compile again";
            progress = "";
            unfinished = "";
          } )

let after_tool ~verdict ~(harness : Harness.t) ~t0 json =
  let file = edited json in
  match root_of (start_dir file (cwd json)) with
  | None -> ""
  | Some root ->
      let s = session json in
      let cf = cursor_file root harness.id s in
      let cursor = read_cursor cf in
      touch harness.id s root;
      let text =
      match judge ~verdict root with
      | Ok (project, (v : Verdict.t)) ->
          write_cursor cf
            { digest = v.digest; seen = List.map key v.findings; blocked = (match cursor with Some c -> c.blocked | None -> "");
              next = v.next; progress = v.progress };
          feedback ~root ~name:(place root project file) ~cursor v
      | Error why ->
          (* The cursor stays: what this tool changed is told with the next one. *)
          Printf.sprintf "lfm %s · not checked: %s The next tool's answer includes this change; lfm agent wait shows the verdict." (place root None file) why
      in
      log root ~harness ~session:s ~event:"tool" ~tool:(str [ "tool_name" ] json) ~t0 text;
      text
[@@ocamlformat "disable"]

(* At the end of a turn: the first touched site with errors, once per verdict. *)
let at_stop ~verdict ~(harness : Harness.t) ~t0 json =
  let s = session json in
  let block =
  List.find_map
    (fun root ->
      match judge ~verdict root with
      | Error _ -> None
      | Ok (project, (v : Verdict.t)) ->
          let cf = cursor_file root harness.id s in
          let cursor = read_cursor cf in
          let blocked = match cursor with Some c -> c.blocked | None -> "" in
          if (Verdict.errors v = 0 && v.unfinished = "") || blocked = v.digest then None
          else (
            write_cursor cf
              { digest = v.digest; seen = List.map key v.findings; blocked = v.digest; next = v.next; progress = v.progress };
            if Verdict.errors v > 0 then
              let first = List.find (fun (d : Diagnostic.t) -> d.severity = Severity.Error) v.findings in
              Some
                (cap
                   (Printf.sprintf "%s has %s: %s %s %s Fix it before finishing; lfm compile shows all."
                      (place root project None) (plural (Verdict.errors v) "error") (Rule_id.to_string first.rule)
                      (where root first) first.message))
            else
              (* No errors, but a page short of built: done is the deploy step, not a clean report. *)
              Some
                (cap
                   (Printf.sprintf
                      "%s is still in the %s phase, so it is not done. next  %s. Continue with it; if only \
                       the user can unblock it, say what they need to decide and finish."
                      (place root project None) v.unfinished v.next))))
    (touched harness.id s)
  in
  List.iter
    (fun root -> log root ~harness ~session:s ~event:"stop" ~tool:None ~t0 (Option.value block ~default:""))
    (touched harness.id s);
  block
[@@ocamlformat "disable"]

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
          let file = Filename.concat dir (Digest.to_hex (Digest.string (session json ^ "\000" ^ call))) in
          match
            Fs.mkdir_p dir;
            Unix.openfile file [ Unix.O_CREAT; Unix.O_EXCL; Unix.O_WRONLY; Unix.O_CLOEXEC ] 0o644
          with
          | fd ->
              Unix.close fd;
              (* Every hook is a fresh process: the clock, not a seed, picks about one claim in 64. *)
              let now = Unix.gettimeofday () in
              if int_of_float (now *. 1e6) mod 64 = 0 then begin
                Array.iter
                  (fun n ->
                    let f = Filename.concat dir n in
                    match Unix.stat f with
                    | st when now -. st.st_mtime > 3600. -> ( try Sys.remove f with Sys_error _ -> ())
                    | _ | (exception Unix.Unix_error _) -> ())
                  (try Sys.readdir dir with Sys_error _ -> [||])
              end;
              false
          | exception Unix.Unix_error (Unix.EEXIST, _, _) -> true
          | exception Unix.Unix_error _ -> false))
[@@ocamlformat "disable"]

(* How long a hook waits for another compile of its site (lfm dev, a parallel tool's hook): well
   inside the harness's own timeout ({!Harness.timeout}), so the hook always answers itself and is
   never killed mid-compile. *)
let wait = 0.6 *. float_of_int Harness.timeout

(* The hook's whole answer, as the harness wants it on stdout. Never fails the harness: a problem
   here answers nothing. *)
let run ?(par = Lfm_par.sequential) ?(wait = wait) ~(harness : Harness.t) ~stop ~input () =
  let t0 = Unix.gettimeofday () in
  let verdict project = Service.verdict ~par ~wait project in
  let json = match Json.of_string input with Ok j -> j | Error _ -> `Assoc [] in
  try
    if claimed json ~stop then ""
    else if stop then
      match (at_stop ~verdict ~harness ~t0 json, harness.render_block) with
      | Some reason, Some block -> block ~reason
      | _ -> ""
    else harness.render_feedback ~text:(after_tool ~verdict ~harness ~t0 json)
  with _ -> ""

(* ── Tests ── *)

let%test
    "after a tool: a tick, then silence, then the new error; at the end of the turn a block, once \
     [budget 1500ms: four compiles]" =
  Lfm_testkit.with_temp_dir "lfm-hook" @@ fun d ->
  let old = Sys.getenv_opt "XDG_STATE_HOME" in
  Unix.putenv "XDG_STATE_HOME" (Filename.concat d "state");
  Fun.protect ~finally:(fun () -> Unix.putenv "XDG_STATE_HOME" (Option.value ~default:"" old))
  @@ fun () ->
  let root = Filename.concat d "site" in
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "lfm-root.json" {|{"url":"https://x.dev","language":"en","description":"A site about tests."}|};
  w "index/lfm.json" {|{"title":"Home"}|};
  let page body =
    w "index/page.html"
      ({|<!doctype html><html lang="{{ page.language }}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>|}
     ^ body ^ {|</h1><p>Text.</p></main></body></html>|})
  in
  page "{{ page.title }}";
  let harness = Option.get (Registry.find "claude") in
  let payload =
    Printf.sprintf {|{"session_id":"s1","cwd":%s,"tool_input":{"file_path":%s}}|}
      (Harness.json_string d)
      (Harness.json_string (Filename.concat root "index/page.html"))
  in
  let hook ?(stop = false) () = run ~harness ~stop ~input:payload () in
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
  Lfm_testkit.with_temp_dir "lfm-hook" @@ fun d ->
  let old = Sys.getenv_opt "XDG_STATE_HOME" in
  Unix.putenv "XDG_STATE_HOME" (Filename.concat d "state");
  Fun.protect ~finally:(fun () -> Unix.putenv "XDG_STATE_HOME" (Option.value ~default:"" old))
  @@ fun () ->
  let root = Filename.concat d "site" in
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "lfm-root.json" {|{"url":"https://x.dev","language":"en","description":"A site about tests."}|};
  w "index/lfm.json" {|{"title":"Home"}|};
  w "index/page.html"
    {|<!doctype html><html lang="{{ page.language }}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1><p>Text.</p></main></body></html>|};
  let harness = Option.get (Registry.find "codex") in
  let payload = Printf.sprintf {|{"session_id":"s5","cwd":%s}|} (Harness.json_string root) in
  let tool = run ~harness ~stop:false ~input:payload () in
  let block = run ~harness ~stop:true ~input:payload () in
  let again = run ~harness ~stop:true ~input:payload () in
  Text.contains tool "0 errors"
  && Text.contains block "still in the research phase"
  && Text.contains block "collect real buyer voices"
  && again = ""

let%test "a site locked past the hook's wait: told it was not checked, then told on the next tool" =
  Lfm_testkit.with_temp_dir "lfm-hook" @@ fun d ->
  let old = Sys.getenv_opt "XDG_STATE_HOME" in
  Unix.putenv "XDG_STATE_HOME" (Filename.concat d "state");
  Fun.protect ~finally:(fun () -> Unix.putenv "XDG_STATE_HOME" (Option.value ~default:"" old))
  @@ fun () ->
  let root = Filename.concat d "site" in
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "lfm-root.json" {|{"url":"https://x.dev","language":"en","description":"A site about tests."}|};
  w "index/lfm.json" {|{"title":"Home"}|};
  w "index/page.html" "<h1>{{ page.nope }}</h1>";
  let harness = Option.get (Registry.find "claude") in
  let payload = Printf.sprintf {|{"session_id":"s2","cwd":%s}|} (Harness.json_string root) in
  let busy =
    Lfm_compile.Lock.with_lock ~root (fun () ->
        run ~wait:0.01 ~harness ~stop:false ~input:payload ())
  in
  let next = run ~harness ~stop:false ~input:payload () in
  (match busy with Ok t -> Text.contains t "not checked" | Error _ -> false)
  && Text.contains next "page.nope"

let%test "a site lfm cannot read as a site: its structure told once, and the turn's end blocked" =
  Lfm_testkit.with_temp_dir "lfm-hook" @@ fun d ->
  let old = Sys.getenv_opt "XDG_STATE_HOME" in
  Unix.putenv "XDG_STATE_HOME" (Filename.concat d "state");
  Fun.protect ~finally:(fun () -> Unix.putenv "XDG_STATE_HOME" (Option.value ~default:"" old))
  @@ fun () ->
  let root = Filename.concat d "site" in
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "lfm-root.json" {|{"url":"https://x.dev","language":"en","description":"A site about tests."}|};
  (* A page's template in a folder with no lfm.json: the page's config was deleted. *)
  w "pricing/page.html" "<h1>Pricing</h1>";
  let harness = Option.get (Registry.find "cursor") in
  let payload =
    Printf.sprintf {|{"conversation_id":"c3","workspace_roots":[%s]}|} (Harness.json_string root)
  in
  let hook ?(stop = false) () = run ~harness ~stop ~input:payload () in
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
  Lfm_testkit.with_temp_dir "lfm-hook" @@ fun d ->
  let old_state = Sys.getenv_opt "XDG_STATE_HOME" in
  Unix.putenv "XDG_STATE_HOME" (Filename.concat d "state");
  Fun.protect ~finally:(fun () -> Unix.putenv "XDG_STATE_HOME" (Option.value ~default:"" old_state))
  @@ fun () ->
  let root = Filename.concat d "site" in
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "lfm-root.json" {|{"url":"https://x.dev","language":"en","description":"A site about tests."}|};
  w "index/lfm.json" {|{"title":"Home"}|};
  w "index/page.html" "<h1>{{ page.nope }}</h1>";
  let claude = Option.get (Registry.find "claude") and cursor = Option.get (Registry.find "cursor") in
  let payload call =
    Printf.sprintf {|{"conversation_id":"c9","tool_use_id":"%s","cursor_version":"1","workspace_roots":[%s]}|} call
      (Harness.json_string root)
  in
  let first = run ~harness:claude ~stop:false ~input:(payload "t1") () in
  let second = run ~harness:cursor ~stop:false ~input:(payload "t1") () in
  (* Outside Cursor nothing is claimed: Claude Code alone runs its hook. *)
  let plain = run ~harness:claude ~stop:false ~input:(Printf.sprintf {|{"session_id":"s9","cwd":%s}|} (Harness.json_string root)) () in
  Text.contains first "page.nope" && second = "" && Text.contains plain "page.nope"
[@@ocamlformat "disable"]
