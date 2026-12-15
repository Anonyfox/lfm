(* A coding harness's adapter, and the kit adapters are built from (section 8, after fennec's
   fastlane). One harness is one [t] in Registry; an adapter owns only what differs: where its hook
   config lives, the events and tool matcher, extra steps (Codex's trust hash, Vibe's flag) and the
   JSON shape its feedback is wrapped in. Installing writes exactly one marked entry per event into
   the user's global config and keeps everything else; detaching removes exactly those. *)
open Lfm_base

type result = { harness : string; path : string; changed : bool; message : string }

type t = {
  id : string;
  name : string;  (** As people call it. *)
  detect : unit -> bool;  (** We run inside it (its environment says so). *)
  installed : unit -> bool;
  live : bool;  (** It is on this machine (its config folder exists). *)
  install : unit -> result;
  uninstall : unit -> result;
  status : unit -> bool;  (** Our hook is in its config now. *)
  render_feedback : text:string -> string;  (** After a tool: the text, in its injection shape. *)
  render_block : (reason:string -> string) option;
      (** At the end of a turn: a block, where it has one. *)
}

(* ── The kit ── *)

let getenv name = match Sys.getenv_opt name with Some "" | None -> None | Some v -> Some v

(* A home folder set for a while (the adapters' self-test), never through the process's
   environment: nothing else in the process sees it, and nothing is left changed. *)
let home_for = Atomic.make None

let home () =
  match Atomic.get home_for with
  | Some h -> h
  | None -> ( match getenv "HOME" with Some h -> h | None -> ".")

let with_home dir f =
  let was = Atomic.exchange home_for (Some dir) in
  Fun.protect ~finally:(fun () -> Atomic.set home_for was) f

let in_home rel = Filename.concat (home ()) rel
let read_file = Fs.read

(* A harness's config is the user's: kept as a link to their dotfiles, it stays one. *)
let write_file path s = Fs.write_atomic ~through_link:true ~durable:true path s

let json_string s =
  let b = Buffer.create (String.length s + 2) in
  Json.escape b s;
  Buffer.contents b

let contains = Text.contains

(* The marker baked into every command we install, so installing is idempotent and detaching exact. *)
let marker = "lfm-agent"

let exe () =
  let e = Sys.executable_name in
  if Filename.is_relative e then Filename.concat (Sys.getcwd ()) e else e

(* After a tool: [lfm agent hook --harness <id>]; at the end of a turn, with [--stop]. *)
let command ?(pre = false) ?(stop = false) ~harness_id () =
  Filename.quote (exe ())
  ^ " agent hook --harness " ^ harness_id
  ^ (if pre then " --pre" else if stop then " --stop" else "")
  ^ " # " ^ marker

let status_message = "lfm checks the site"

(* Seconds a harness gives the hook. A cold compile with new images can take seconds; a hook the
   harness kills tells the agent nothing, so the bound is generous and the hook's own waits stay
   inside it. *)
let timeout = 60

(* Two shapes of hooks file. Claude Code, Codex and Gemini nest:
   hooks.<event>[] of {matcher, hooks:[{type, command, timeout, statusMessage}]}, [timeout] in seconds
   for Claude and Codex, milliseconds for Gemini. Cursor's is flat: {version: 1, hooks: {<event>:
   [{command, matcher?, timeout}]}}. *)
type shape = Nested of { timeout : int } | Flat

let entry shape ~matcher ~command : Json.t =
  let matcher = match matcher with Some m -> [ ("matcher", `String m) ] | None -> [] in
  match shape with
  | Nested { timeout } ->
      `Assoc
        (matcher
        @ [
            ( "hooks",
              `List
                [
                  `Assoc
                    [
                      ("type", `String "command");
                      ("command", `String command);
                      ("timeout", `Int timeout);
                      ("statusMessage", `String status_message);
                    ];
                ] );
          ])
  | Flat -> `Assoc ([ ("command", `String command) ] @ matcher @ [ ("timeout", `Int timeout) ])

(* What a shape sets at the top of the file besides the hooks. *)
let top = function Nested _ -> [] | Flat -> [ ("version", `Int 1) ]

let pretty (j : Json.t) =
  match Json_src.canonical ~file:"hooks" (Json.to_string j) with
  | Ok s -> s
  | Error _ -> Json.to_string j ^ "\n"

let ours (j : Json.t) = contains (Json.to_string j) marker

let replace k v l =
  if List.mem_assoc k l then List.map (fun (k', v') -> if k' = k then (k, v) else (k', v')) l
  else l @ [ (k, v) ]

(* The config with our entry for [event] replaced by [e], everything else kept; refused when the file
   is not a JSON object, or its hooks or the event's list are not what the shape says. *)
let merge shape text ~event (e : Json.t) =
  match if String.trim text = "" then Ok (`Assoc []) else Json.of_string text with
  | Error why -> Error ("the config is not valid JSON (" ^ why ^ "); left unchanged")
  | Ok (`Assoc fields) ->
      let hooks =
        match List.assoc_opt "hooks" fields with
        | None -> Ok []
        | Some (`Assoc h) -> Ok h
        | Some _ -> Error "hooks is not an object; left unchanged"
      in
      Result.bind hooks (fun hooks ->
          let current =
            match List.assoc_opt event hooks with
            | None -> Ok []
            | Some (`List c) -> Ok c
            | Some _ -> Error ("hooks." ^ event ^ " is not a list; left unchanged")
          in
          Result.map
            (fun current ->
              let list = `List (List.filter (fun x -> not (ours x)) current @ [ e ]) in
              let fields = replace "hooks" (`Assoc (replace event list hooks)) fields in
              pretty (`Assoc (List.fold_left (fun f (k, v) -> replace k v f) fields (top shape))))
            current)
  | Ok _ -> Error "the config is not a JSON object; left unchanged"

(* The config without our entries, in every event; an emptied event, and emptied hooks, go too. *)
let strip text =
  match Json.of_string text with
  | Ok (`Assoc fields) -> (
      match List.assoc_opt "hooks" fields with
      | Some (`Assoc hooks) ->
          let changed = ref false in
          let hooks =
            List.filter_map
              (fun (event, v) ->
                match v with
                | `List l ->
                    let kept = List.filter (fun x -> not (ours x)) l in
                    if List.length kept <> List.length l then changed := true;
                    if kept = [] then None else Some (event, `List kept)
                | v -> Some (event, v))
              hooks
          in
          if not !changed then Ok None
          else
            Ok
              (Some
                 (pretty
                    (`Assoc
                       (if hooks = [] then List.remove_assoc "hooks" fields
                        else replace "hooks" (`Assoc hooks) fields))))
      | _ -> Ok None)
  | Ok _ -> Ok None
  | Error why -> Error ("the config is not valid JSON (" ^ why ^ ")")

let result harness_id path changed message = { harness = harness_id; path; changed; message }

(* Our entries for these events in one hooks file of this shape, idempotently. *)
let install_hooks shape ~harness_id ~path entries =
  let old = Option.value (read_file path) ~default:"" in
  let next =
    List.fold_left
      (fun acc (event, matcher, command) ->
        Result.bind acc (fun text -> merge shape text ~event (entry shape ~matcher ~command)))
      (Ok old) entries
  in
  match next with
  | Error m -> result harness_id path false m
  | Ok next ->
      let changed = String.trim old <> String.trim next in
      if changed then write_file path next;
      result harness_id path changed
        (if changed then "hooks installed; other settings kept" else "hooks already installed")

let uninstall_json ~harness_id ~path =
  match read_file path with
  | None -> result harness_id path false "no config"
  | Some text -> (
      match strip text with
      | Error m -> result harness_id path false m
      | Ok None -> result harness_id path false "no lfm hook"
      | Ok (Some next) ->
          write_file path next;
          result harness_id path true "lfm hooks removed; other settings kept")

(* A post-only install from a previous build still needs its pre-tool entry. *)
let has_marker path =
  let pre t = contains t (" --pre # " ^ marker) in
  match read_file path with
  | Some t when contains t marker ->
      pre t
      || Filename.basename path = "PostToolUse"
         && Option.fold ~none:false ~some:pre
              (read_file (Filename.concat (Filename.dirname path) "PreToolUse"))
  | _ -> false

(* Cline: one executable script per event in a hooks folder; a script that is not ours is left. *)
let install_script ~harness_id ~path ~command =
  let body = "#!/bin/sh\n# " ^ marker ^ "\nexec " ^ command ^ "\n" in
  match read_file path with
  | Some old when not (contains old marker) ->
      result harness_id path false "left your own hook there"
  | Some old when old = body -> result harness_id path false "hook already installed"
  | _ ->
      write_file path body;
      (try Unix.chmod path 0o755 with Unix.Unix_error _ -> ());
      result harness_id path true "hook installed"

let uninstall_script ~harness_id ~path =
  match read_file path with
  | Some old when contains old marker ->
      (try Sys.remove path with Sys_error _ -> ());
      result harness_id path true "lfm hook removed"
  | Some _ -> result harness_id path false "left your own hook there"
  | None -> result harness_id path false "no lfm hook"

(* ── Adapters ── *)

type event = { on : string; matcher : string option; stop : bool }

let after ?matcher on = { on; matcher; stop = false }
let at_stop on = { on; matcher = None; stop = true }

(* What every adapter shares: detected by its environment, on the machine when one of its folders is,
   hooked while its config holds our marker. [config] and [dirs] are relative to the home folder. *)
let adapter ?dirs ?render_block ~id ~name ~env ~config ~live ~install ~uninstall ~render_feedback ()
    =
  let dirs =
    match dirs with Some d -> d | None -> [ List.hd (String.split_on_char '/' config) ]
  in
  {
    id;
    name;
    detect = (fun () -> List.exists (fun v -> getenv v <> None) env);
    installed = (fun () -> List.exists (fun d -> Sys.file_exists (in_home d)) dirs);
    live;
    install = (fun () -> install ~harness_id:id ~path:(in_home config));
    uninstall = (fun () -> uninstall ~harness_id:id ~path:(in_home config));
    status = (fun () -> has_marker (in_home config));
    render_feedback;
    render_block;
  }

(* An adapter whose hooks live in a JSON file of [shape]: one entry per event, each running
   [lfm agent hook --harness <id>]. [trust] and [untrust] see the entries with their commands. *)
let json_adapter ?(trust = ignore) ?(untrust = ignore) ?render_block ~shape ~id ~name ~env ~config
    ~live ~events ~render_feedback () =
  let entries () =
    List.map
      (fun e ->
        ( e,
          command
            ~pre:(List.mem e.on [ "PreToolUse"; "BeforeTool"; "preToolUse" ])
            ~stop:e.stop ~harness_id:id () ))
      events
  in
  let plain l = List.map (fun (e, c) -> (e.on, e.matcher, c)) l in
  adapter ?render_block ~id ~name ~env ~config ~live ~render_feedback
    ~install:(fun ~harness_id ~path ->
      let es = entries () in
      let r = install_hooks shape ~harness_id ~path (plain es) in
      trust es;
      r)
    ~uninstall:(fun ~harness_id ~path ->
      untrust (entries ());
      uninstall_json ~harness_id ~path)
    ()

(* ── Feedback shapes ── *)

(* Claude Code, Codex and Gemini: hookSpecificOutput.additionalContext; nothing for nothing. *)
let render_camel ~event ~text =
  if String.trim text = "" then ""
  else
    Printf.sprintf {|{"hookSpecificOutput":{"hookEventName":%s,"additionalContext":%s}}|}
      (json_string event) (json_string text)

(* Cline: {"contextModification": …}; {} is its no-op. *)
let render_cline ~text =
  if String.trim text = "" then "{}"
  else Printf.sprintf {|{"contextModification":%s}|} (json_string text)

(* Cursor and Vibe: snake_case. *)
let render_cursor ~text =
  if String.trim text = "" then ""
  else Printf.sprintf {|{"additional_context":%s}|} (json_string text)

(* Cursor ends a turn by sending the reason on as the next message. *)
let render_cursor_block ~reason = Printf.sprintf {|{"followup_message":%s}|} (json_string reason)

(* Claude Code and Codex end a turn with {"decision": "block", "reason": …}. *)
let render_stop_block ~reason =
  Printf.sprintf {|{"decision":"block","reason":%s}|} (json_string reason)
