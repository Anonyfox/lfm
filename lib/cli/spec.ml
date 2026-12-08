type flag = { long : string; value : string option; doc : string }
type positional = { pname : string; doc : string; many : bool; optional : bool }
type agent = Attach | Detach | Status | Hook | Wait
type skills = Print | Install

type verb =
  | Init
  | Compile
  | Check
  | Dev
  | Fmt
  | Config
  | Rules
  | Skills of skills
  | Agent of agent
  | Version

type action = { word : string; adoc : string; verb : verb; args : positional list }

type command = {
  name : string;
  summary : string;
  default : verb option;
  positionals : positional list;
  actions : action list;
  flags : flag list;
  doc : string;
}

let json =
  { long = "json"; value = None; doc = "print the report as JSON; it mirrors the human report" }

let strict =
  {
    long = "strict-warnings";
    value = None;
    doc = "exit 1 while any warning remains or, for compile, a page is short of built";
  }

let site = { long = "site"; value = None; doc = "create a site root: lfm-root.json and _shared/" }

let origin =
  {
    long = "origin";
    value = Some "URL";
    doc = "judge a loopback URL as if served from this origin";
  }

let harness =
  { long = "harness"; value = Some "ID"; doc = "the harness that runs the hook: claude, codex, …" }

let stop = { long = "stop"; value = None; doc = "the end of the agent's turn, not a tool" }

let source =
  { long = "source"; value = Some "DIR"; doc = "pair a URL with the site or page that built it" }

let lang = { long = "lang"; value = Some "TAG"; doc = "the language of a text file (BCP 47)" }

let port =
  { long = "port"; value = Some "N"; doc = "port to listen on (default 8080; 0 picks a free one)" }

let open_ = { long = "open"; value = None; doc = "open the preview in the default browser" }
let agents = { long = "agents"; value = None; doc = "install into .agents/skills" }
let claude = { long = "claude"; value = None; doc = "install into .claude/skills" }
let global = { long = "global"; value = None; doc = "install into the home directory" }
let force = { long = "force"; value = None; doc = "also replace copies the project changed" }
let pos ?(many = false) ?(optional = true) pname doc = { pname; doc; many; optional }
let act ?(args = []) word adoc verb = { word; adoc; verb; args }

(* A command without actions does [verb]; one with actions does [verb] when no action word is given,
   or needs one when [verb] is [None]. *)
let cmd ?(positionals = []) ?(actions = []) ?(flags = []) ~summary ~doc name verb =
  { name; summary; default = verb; positionals; actions; flags = flags @ [ json ]; doc }

let version =
  cmd "version" ~summary:"Print the version and the linked engines" ~doc:"" (Some Version)

let commands =
  [
    cmd "init" ~summary:"Create a page that compiles cleanly, standalone or inside a site"
      ~positionals:[ pos "path" "folder to create the page in (default: the current one)" ]
      ~flags:[ site ]
      ~doc:
        "Inside a site the page's lfm.json starts empty and inherits everything from lfm-root.json."
      (Some Init);
    cmd "compile"
      ~summary:"Check and build everything under the targets: a site, a page or a deliverable"
      ~positionals:
        [ pos ~many:true "target" "a site, group, page or deliverable folder (default: here)" ]
      ~flags:[ strict ]
      ~doc:
        "Every check and every artifact, every time; nothing is written until verification passes. \
         There is no release mode: one compile does everything within its budget."
      (Some Compile);
    cmd "check" ~summary:"Check any built page or site, however it was made"
      ~positionals:[ pos ~optional:false "target" "a URL, a folder or a file (.html, .txt, .md)" ]
      ~flags:[ origin; source; lang; strict ]
      ~doc:"A path inside a site's output is paired with its source automatically." (Some Check);
    cmd "dev" ~summary:"Serve a live preview of every page, rebuilt on every save"
      ~positionals:[ pos "path" "the site or page to serve (default: here)" ]
      ~flags:[ port; open_ ]
      ~doc:"Listens on 127.0.0.1 only. /_dev/ shows every page with its findings." (Some Dev);
    cmd "fmt" ~summary:"Format templates, components and config"
      ~positionals:[ pos ~many:true "target" "folders or files (default: here)" ]
      ~doc:"Compile reports unformatted files; fmt is the one command that rewrites them."
      (Some Fmt);
    cmd "config" ~summary:"Show a page's effective config and where each value comes from"
      ~positionals:
        [
          pos ~optional:false "page" "the page folder"; pos "key" "one key, with its documentation";
        ]
      ~doc:"Values inherited from lfm-root.json show their origin." (Some Config);
    cmd "rules" ~summary:"List every check, or explain one"
      ~positionals:[ pos "rule" "a rule ID or family, such as design.eyebrows or design" ]
      ~doc:"Levels are set in lfm.json; limits only tighten in a site." (Some Rules);
    cmd "skills" ~summary:"Print or install the process guides for agents"
      ~positionals:[ pos "topic" "a skill to print" ]
      ~actions:
        [
          act "install" "put every skill where agents load them" (Skills Install)
            ~args:[ pos "dir" "with install: the folder to install into (default: here)" ];
        ]
      ~flags:[ agents; claude; global; force ]
      ~doc:"Installing also attaches the agent hooks when run inside a recognised harness."
      (Some (Skills Print));
    cmd "agent" ~summary:"Install, inspect or run the agent harness hooks"
      ~actions:
        [
          act "attach" "install the hooks into every harness found" (Agent Attach);
          act "detach" "remove exactly lfm's hooks" (Agent Detach);
          act "status" "show what is installed, and test every adapter" (Agent Status);
          act "hook" "run as a harness hook (called by the harness)" (Agent Hook);
          act "wait" "block until the next verdict" (Agent Wait);
        ]
      ~flags:[ harness; stop ]
      ~doc:"Hooks compile in process and report only what changed since the agent last looked."
      None;
    version;
  ]

let find name = List.find_opt (fun c -> c.name = name) commands

let positionals ps =
  String.concat ""
    (List.map
       (fun p ->
         let n = p.pname ^ if p.many then "…" else "" in
         if p.optional then " [" ^ n ^ "]" else " <" ^ n ^ ">")
       ps)

(* Actions without arguments read as one choice (agent attach|detach); otherwise each form is its own
   alternative (skills [topic] | install [dir]). *)
let usage c =
  let b = Buffer.create 80 in
  Buffer.add_string b ("lfm " ^ c.name);
  (if c.default = None && List.for_all (fun a -> a.args = []) c.actions then (
     if c.actions <> [] then
       Buffer.add_string b (" " ^ String.concat "|" (List.map (fun a -> a.word) c.actions));
     Buffer.add_string b (positionals c.positionals))
   else
     let forms =
       (if c.default = None then [] else [ positionals c.positionals ])
       @ List.map (fun a -> " " ^ a.word ^ positionals a.args) c.actions
     in
     Buffer.add_string b (String.concat " |" forms));
  List.iter
    (fun f ->
      Buffer.add_string b
        (" [--" ^ f.long ^ match f.value with Some v -> " " ^ v ^ "]" | None -> "]"))
    c.flags;
  Buffer.contents b

let retired =
  [
    ("build", "compile"); ("serve", "dev"); ("doctor", "version"); ("help", "lfm <command> --help");
  ]

let%test "usage is generated from the spec" =
  match find "compile" with
  | Some c -> usage c = "lfm compile [target…] [--strict-warnings] [--json]"
  | None -> false

let%test "an action with arguments is its own form of the command" =
  match (find "skills", find "agent") with
  | Some s, Some a ->
      usage s
      = "lfm skills [topic] | install [dir] [--agents] [--claude] [--global] [--force] [--json]"
      && usage a = "lfm agent attach|detach|status|hook|wait [--harness ID] [--stop] [--json]"
  | _ -> false

let%test "every command has a summary, names unique, flags unique per command, --json last" =
  let rec unique = function [] -> true | x :: r -> (not (List.mem x r)) && unique r in
  unique (List.map (fun c -> c.name) commands)
  && List.for_all
       (fun c ->
         c.summary <> ""
         && unique (List.map (fun f -> f.long) c.flags)
         && match List.rev c.flags with f :: _ -> f.long = "json" | [] -> false)
       commands
