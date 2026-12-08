type flag = { long : string; value : string option; doc : string }
type positional = { pname : string; doc : string; many : bool; optional : bool }

type command = {
  name : string;
  summary : string;
  positionals : positional list;
  actions : (string * string) list;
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

let pos ?(many = false) ?(optional = true) pname doc = { pname; doc; many; optional }

let cmd ?(positionals = []) ?(actions = []) ?(flags = []) ~summary ~doc name =
  { name; summary; positionals; actions; flags = flags @ [ json ]; doc }

let version = cmd "version" ~summary:"Print the version and the linked engines" ~doc:""

let commands =
  [
    cmd "init" ~summary:"Create a page that compiles cleanly, standalone or inside a site"
      ~positionals:[ pos "path" "folder to create the page in (default: the current one)" ]
      ~flags:[ site ]
      ~doc:
        "Inside a site the page's lfm.json starts empty and inherits everything from lfm-root.json.";
    cmd "compile"
      ~summary:"Check and build everything under the targets: a site, a page or a deliverable"
      ~positionals:
        [ pos ~many:true "target" "a site, group, page or deliverable folder (default: here)" ]
      ~flags:[ strict ]
      ~doc:
        "Every check and every artifact, every time; nothing is written until verification passes. \
         There is no release mode: one compile does everything within its budget.";
    cmd "check" ~summary:"Check any built page or site, however it was made"
      ~positionals:[ pos ~optional:false "target" "a URL, a folder or a file (.html, .txt, .md)" ]
      ~flags:
        [
          origin;
          source;
          { long = "lang"; value = Some "TAG"; doc = "the language of a text file (BCP 47)" };
          strict;
        ]
      ~doc:"A path inside a site's output is paired with its source automatically.";
    cmd "dev" ~summary:"Serve a live preview of every page, rebuilt on every save"
      ~positionals:[ pos "path" "the site or page to serve (default: here)" ]
      ~flags:
        [
          {
            long = "port";
            value = Some "N";
            doc = "port to listen on (default 8080; 0 picks a free one)";
          };
          { long = "open"; value = None; doc = "open the preview in the default browser" };
        ]
      ~doc:"Listens on 127.0.0.1 only. /_dev/ shows every page with its findings.";
    cmd "fmt" ~summary:"Format templates, components and config"
      ~positionals:[ pos ~many:true "target" "folders or files (default: here)" ]
      ~doc:"Compile reports unformatted files; fmt is the one command that rewrites them.";
    cmd "config" ~summary:"Show a page's effective config and where each value comes from"
      ~positionals:
        [
          pos ~optional:false "page" "the page folder"; pos "key" "one key, with its documentation";
        ]
      ~doc:"Values inherited from lfm-root.json show their origin.";
    cmd "rules" ~summary:"List every check, or explain one"
      ~positionals:[ pos "rule" "a rule ID or family, such as design.eyebrows or design" ]
      ~doc:"Levels are set in lfm.json; limits only tighten in a site.";
    cmd "skills" ~summary:"Print or install the process guides for agents"
      ~positionals:
        [
          pos "topic" "a skill to print, or install";
          pos "dir" "with install: the folder to install into (default: here)";
        ]
      ~flags:
        [
          { long = "agents"; value = None; doc = "install into .agents/skills" };
          { long = "claude"; value = None; doc = "install into .claude/skills" };
          { long = "global"; value = None; doc = "install into the home directory" };
          { long = "force"; value = None; doc = "also replace copies the project changed" };
        ]
      ~doc:"Installing also attaches the agent hooks when run inside a recognised harness.";
    cmd "agent" ~summary:"Install, inspect or run the agent harness hooks"
      ~actions:
        [
          ("attach", "install the hooks into every harness found");
          ("detach", "remove exactly lfm's hooks");
          ("status", "show what is installed, and test every adapter");
          ("hook", "run as a harness hook (called by the harness)");
          ("wait", "block until the next verdict");
        ]
      ~flags:[ harness; stop ]
      ~doc:"Hooks compile in process and report only what changed since the agent last looked.";
    version;
  ]

let find name = List.find_opt (fun c -> c.name = name) commands

let usage c =
  let b = Buffer.create 80 in
  Buffer.add_string b ("lfm " ^ c.name);
  if c.actions <> [] then Buffer.add_string b (" " ^ String.concat "|" (List.map fst c.actions));
  List.iter
    (fun p ->
      let n = p.pname ^ if p.many then "…" else "" in
      Buffer.add_string b (if p.optional then " [" ^ n ^ "]" else " <" ^ n ^ ">"))
    c.positionals;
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

let%test "every command has a summary, names unique, flags unique per command, --json last" =
  let rec unique = function [] -> true | x :: r -> (not (List.mem x r)) && unique r in
  unique (List.map (fun c -> c.name) commands)
  && List.for_all
       (fun c ->
         c.summary <> ""
         && unique (List.map (fun f -> f.long) c.flags)
         && match List.rev c.flags with f :: _ -> f.long = "json" | [] -> false)
       commands
