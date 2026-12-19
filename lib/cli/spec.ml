type flag = {
  long : string;
  short : char option;
  value : string option;
  repeat : bool;
  doc : string;
}

type positional = { pname : string; doc : string; many : bool; optional : bool }
type agent = Attach | Detach | Status | Hook | Wait
type skills = Print | Install
type tool = Score | Critical | Slop | Read | Shot | Images | Icons | Inspect
type book = Next
type paper = Cite

type verb =
  | Init
  | Compile
  | Check
  | Dev
  | Fmt
  | Migrate
  | Config
  | Rules
  | Skills of skills
  | Agent of agent
  | Tools of tool
  | Book of book
  | Paper of paper
  | Version

type action = {
  word : string;
  adoc : string;
  verb : verb;
  args : positional list;
  aflags : flag list;
  ahelp : string;
  examples : string list;
}

type command = {
  name : string;
  summary : string;
  default : verb option;
  positionals : positional list;
  actions : action list;
  flags : flag list;
  doc : string;
}

let flag ?short ?value ?(repeat = false) long doc = { long; short; value; repeat; doc }
let json = flag "json" "print the report as JSON; it mirrors the human report"
let licenses = flag "licenses" "print the licences of the software and data built into lfm"

let strict =
  flag "strict-warnings"
    "exit 1 while any warning remains or, for compile, a page is short of built"

let site = flag "site" "create a site root: lfm-root.json and _shared/"
let origin = flag ~value:"URL" "origin" "judge a loopback URL as if served from this origin"
let harness = flag ~value:"ID" "harness" "the harness that runs the hook: claude, codex, …"
let pre = flag "pre" "the beginning of a tool call"
let stop = flag "stop" "the end of the agent's turn, not a tool"
let source = flag ~value:"DIR" "source" "pair a URL with the site or page that built it"
let lang = flag ~value:"TAG" "lang" "the language of a text file (BCP 47)"

let rules =
  flag ~value:"LIST" "rules"
    "report only these rule families or IDs (seo,a11y); -design leaves one out"

let profile =
  flag ~value:"NAME" "profile"
    "merge each config's NAME overlay (lfm.NAME.json, lfm-root.NAME.json) over it; output goes to \
     output-NAME/ (_output-NAME/ in a site)"

let intensity =
  flag ~value:"LEVEL" "intensity"
    "judge pages at restrained, balanced or immersive (default: their source's, else none)"

let port = flag ~value:"N" "port" "port to listen on (default 8080; 0 picks a free one)"
let open_ = flag "open" "open the preview in the default browser"
let agents = flag "agents" "install into .agents/skills"
let claude = flag "claude" "install into .claude/skills"
let global = flag "global" "install into the home directory"
let force = flag "force" "also replace copies the project changed"
let write = flag "write" "apply the plan; only on a clean git tree, and only when no error stands"

(* The tools' flags (rewrite/tools.md). *)
let out = flag ~short:'o' ~value:"PATH" "out" "where to write: a file, a folder, or - for stdout"
let base = flag ~value:"URL|DIR" "base" "with - (stdin): where the page's relative links resolve"

let min_scores =
  flag ~value:"SCORES" "min" "exit 1 below these scores: 90 for all four, or performance=95,seo=100"

let lhr =
  flag "lhr"
    "Lighthouse's own report JSON; with -o .lighthouseci/ for several pages, lhci upload reads them"

let css =
  flag ~value:"FILE|URL" ~repeat:true "css"
    "a stylesheet the page uses but does not link (repeatable)"

let inline =
  flag "inline" "print the page itself: critical CSS inlined, stylesheets loaded without blocking"

let widths =
  flag ~value:"WIDTHS" "width"
    "phone, tablet, desktop or pixels, comma-separated (default: all three)"

let named_widths =
  flag ~value:"WIDTHS" "width" "phone, tablet or desktop, comma-separated (default: all three)"

let scroll =
  flag "scroll" "a frame every half screen, as a visitor scrolls, instead of the full page"

let dark = flag "dark" "the page in dark mode"
let reduced = flag "reduced-motion" "the page with reduced motion asked for"
let no_scripts = flag "no-scripts" "the page as served, without running its scripts"

let scale =
  flag ~value:"N" "scale" "1 or 2 device pixels per CSS pixel (default: 2 on phone, else 1)"

let max_score = flag ~value:"N" "max" "flag from this score instead of 50"
let kind = flag ~value:"KIND" "kind" "fiction, or prose (copy and nonfiction; the default)"
let chapter = flag ~value:"N" "chapter" "the chapter to prepare, instead of the next planned one"

let show =
  flag ~value:"NAME" "show"
    "what the plan and the ledger hold on one name, instead of the packet: its cast or canon entry \
     and the ledger rows that mention it"

let dir =
  flag ~value:"DIR" "dir"
    "the page folder whose deliverables/paper takes the reference (default: here)"

let cite_title =
  flag ~value:"TITLE" "title" "the document's title, when the page or PDF does not state it"

let cite_year =
  flag ~value:"YYYY" "year" "the year it was published, when the document does not state it"

let cite_author =
  flag ~repeat:true ~value:"NAME" "author"
    "an author, \"Family, Given\" for a person, a name without a comma for an organisation; repeat \
     for each, in order"

let cite_publisher =
  flag ~value:"NAME" "publisher"
    "the organisation that published it, when the document does not say"

let shown_at =
  flag ~value:"PX" "width" "the width the image shows at, in CSS px: 1× and 2× variants"

let sizes =
  flag ~value:"SIZES" "sizes"
    "the img sizes attribute; widths from 480 to 2400 px are chosen from it"

let name = flag ~value:"NAME" "name" "the site's name in the web app manifest"

let after =
  flag ~value:"MS" "after"
    "the page as its scripts leave it this many ms after load (default: as served)"

let props =
  flag ~value:"PROPS" "props"
    "CSS properties to show instead of lfm's key values, comma-separated (shorthands expand)"

let pos ?(many = false) ?(optional = true) pname doc = { pname; doc; many; optional }

let act ?(args = []) ?(flags = []) ?(help = "") ?(examples = []) word adoc verb =
  { word; adoc; verb; args; aflags = flags; ahelp = help; examples }

(* A command without actions does [verb]; one with actions does [verb] when no action word is given,
   or needs one when [verb] is [None]. *)
let cmd ?(positionals = []) ?(actions = []) ?(flags = []) ~summary ~doc name verb =
  { name; summary; default = verb; positionals; actions; flags = flags @ [ json ]; doc }

let version =
  cmd "version" ~summary:"Print the version and the linked engines" ~flags:[ licenses ] ~doc:""
    (Some Version)

let commands =
  [
    cmd "init" ~summary:"Create a page that compiles cleanly, standalone or inside a site"
      ~positionals:[ pos "path" "folder to create the page in (default: the current one)" ]
      ~flags:[ site ]
      ~doc:
        "Inside a site the page's lfm.json holds only its title and description; everything else \
         comes from lfm-root.json."
      (Some Init);
    cmd "compile"
      ~summary:"Check and build everything under the targets: a site, a page or a deliverable"
      ~positionals:
        [
          pos ~many:true "target"
            "a site, group, page or deliverable folder (default: the whole project)";
        ]
      ~flags:[ profile; strict ]
      ~doc:
        "Every check and every artifact, every time; nothing is written until verification passes. \
         There is no release mode: one compile does everything within its budget. A profile (a \
         preview with test checkouts and noindex, say) is a second, fully checked build from the \
         same source."
      (Some Compile);
    cmd "check" ~summary:"Check any built page or site, however it was made"
      ~positionals:[ pos ~optional:false "target" "a URL, a folder or a file (.html, .txt, .md)" ]
      ~flags:[ origin; source; lang; intensity; rules; strict ]
      ~doc:
        "A path inside a site's output is paired with its source automatically; a profile's output \
         (output-NAME/ or _output-NAME/) with that profile's config."
      (Some Check);
    cmd "dev" ~summary:"Serve a live preview of every page, rebuilt on every save"
      ~positionals:[ pos "path" "the site or page to serve (default: here)" ]
      ~flags:[ port; open_; flag "stop" "stop the running preview for this site" ]
      ~doc:"Listens on 127.0.0.1 only. /_dev/ shows every page with its findings." (Some Dev);
    cmd "fmt" ~summary:"Format templates, components and config"
      ~positionals:[ pos ~many:true "target" "folders or files (default: here)" ]
      ~doc:"Compile reports unformatted files; fmt is the one command that rewrites them."
      (Some Fmt);
    cmd "migrate" ~summary:"Move a Go lfm project or site to this lfm, proven before written"
      ~positionals:[ pos "path" "the Go project or the folder holding several (default: here)" ]
      ~flags:[ write ]
      ~doc:
        "Without --write: the plan, its findings and the proof that every page renders as its old \
         output, nothing written. With --write: the plan applied on a clean git tree; git is the \
         undo. lfm skills migrate covers what is left to the agent."
      (Some Migrate);
    cmd "config" ~summary:"Show a page's effective config and where each value comes from"
      ~positionals:
        [
          pos ~optional:false "page" "the page folder"; pos "key" "one key, with its documentation";
        ]
      ~flags:[ profile ]
      ~doc:"Values inherited from lfm-root.json show their origin, a profile's from its overlay."
      (Some Config);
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
          act "wait"
            ~args:[ pos "path" "the site or page (default: here)" ]
            "block until the next verdict" (Agent Wait);
        ]
      ~flags:[ harness; pre; stop ]
      ~doc:
        "The first hook starts lfm dev. Hooks report only what changed since the agent last looked."
      None;
    cmd "book" ~summary:"Prepare a book's next chapter: its context packet"
      ~actions:
        [
          act "next" "the packet for the next planned chapter, to write it from" (Book Next)
            ~args:[ pos "page" "the page folder that sells the book (default: here)" ]
            ~flags:[ chapter; show ]
            ~help:
              "Prints, as Markdown and in this order: the voice and its sample, the book's \
               promise, change, spark and arc, the ledger so far, the cast and canon on stage, \
               open threads and the cast absent for five chapters or more, what the book already \
               uses often, how the last chapter ended, and last this chapter's row. Write the \
               chapter whole from it, then compile. --show prints only what the plan and the \
               ledger hold on one name, when the packet leaves someone out."
            ~examples:
              [ "lfm book next"; "lfm book next shop/ --chapter 7"; "lfm book next --show Marie" ];
        ]
      ~doc:"The book's plan lives in deliverables/book/concept.md; lfm compile checks it all."
      None;
    cmd "paper" ~summary:"Fetch a paper's reference from its registry and write its entry"
      ~actions:
        [
          act "cite"
            "fetch a work by DOI, arXiv id, ISBN or address; write its BibTeX entry and record"
            (Paper Cite)
            ~args:
              [
                pos ~optional:false "id"
                  "a DOI, an arXiv id, an ISBN, or the http(s) address of a report, standard or \
                   web page";
              ]
            ~flags:[ dir; cite_title; cite_year; cite_author; cite_publisher ]
            ~help:
              "Fetches the work's record from Crossref (a DOI), arXiv (an arXiv id), OpenAlex or \
               Open Library (an ISBN), or fetches a report, standard or web page from its address \
               and reads its metadata, then appends its BibTeX entry to \
               deliverables/paper/references.bib under a key it prints, and its record to \
               references.lock (for a document: its address, the day and a SHA-256 of its bytes). \
               A document that does not state its title or year needs --title or --year; given \
               values the document does not confirm are recorded as supplied. Cite the work as \
               [@key]. A work cited before keeps its key; a retracted work is not written. This is \
               the only command that goes online for a paper: compile checks every entry against \
               the lock."
            ~examples:
              [
                "lfm paper cite 10.1038/nature14539";
                "lfm paper cite arXiv:1706.03762";
                "lfm paper cite https://doi.org/10.1126/science.aaa8415 --dir shop/";
                "lfm paper cite 978-0-262-03384-8";
                "lfm paper cite https://example.org/pilot-report.pdf --year 2023";
              ];
        ]
      ~doc:"The paper's plan lives in deliverables/paper/concept.md; lfm compile checks it all."
      None;
    cmd "tools"
      ~summary:
        "Single jobs on any page or text: Lighthouse scores, critical CSS, screenshots, AI-text, \
         images, icons, inspect"
      ~actions:
        (let page = pos ~optional:false "input" "a file, a folder, a URL, or - for stdin" in
         [
           act "score" "Lighthouse scores without Chrome, in milliseconds, the same every run"
             (Tools Score) ~args:[ page ]
             ~flags:[ min_scores; lhr; out; origin; base ]
             ~help:
               "Performance, accessibility, best practices and SEO, as Lighthouse 13.7 scores a \
                phone: its audits, weights and curves, with the metrics simulated from what the \
                page loads. A folder or a sitemap scores every page. No repeated runs: every run \
                gives the same numbers."
             ~examples:
               [
                 "lfm tools score https://example.com/";
                 "lfm tools score dist/ --min 90";
                 "lfm tools score https://example.com/sitemap.xml --lhr -o .lighthouseci/";
               ];
           act "critical" "Critical CSS, verified by laying the page out again" (Tools Critical)
             ~args:[ page ]
             ~flags:[ inline; css; out; origin; base ]
             ~help:
               "The rules the first screen needs at phone, tablet and desktop width, matched as \
                browsers match them, then proven: the page laid out with only those rules must \
                show its first screens unchanged, or nothing is written. Prints the CSS, or with \
                --inline the page itself."
             ~examples:
               [
                 "lfm tools critical page.html > critical.css";
                 "lfm tools critical https://example.com/ --inline -o index.html";
                 "lfm tools critical dist/ --inline -o dist/";
               ];
           act "slop" "Does this read as AI-written? Prose in 8 languages, with its tells"
             (Tools Slop)
             ~args:
               [
                 pos ~optional:false ~many:true "input" "Markdown, text or HTML files, a URL, or -";
               ]
             ~flags:[ lang; max_score ]
             ~help:
               "A calibrated estimate of whether prose shares the habits of generated text (about \
                1-2 % of human texts flag), the passages that weigh most, and the stock phrases. \
                Exit 1 when a text flags. Offline, about 2 ms a page."
             ~examples:
               [
                 "lfm tools slop draft.md";
                 "lfm tools slop chapter-*.md --lang de";
                 "pbpaste | lfm tools slop -";
               ];
           act "read"
             "Does this keep the reader? Continuity, pace and signposting against human text"
             (Tools Read)
             ~args:
               [
                 pos ~optional:false ~many:true "input" "Markdown, text or HTML files, a URL, or -";
               ]
             ~flags:[ lang; kind ]
             ~help:
               "The reader model: whether things keep their names, whether a story moves, whether \
                anything stands against anything, how often time is signposted, and sentence \
                length, each set against the range of human fiction or prose in the same language, \
                with the passage to redraft. Warnings only. Texts of 1,000 words or more; offline."
             ~examples:
               [
                 "lfm tools read chapters/*.md --kind fiction";
                 "lfm tools read page.html";
                 "pbpaste | lfm tools read - --kind fiction --lang de";
               ];
           act "shot"
             "Screenshots without a browser: full pages, every screen of a scroll, or a PDF's pages"
             (Tools Shot) ~args:[ page ]
             ~flags:[ out; widths; scroll; dark; reduced; no_scripts; scale; origin; base ]
             ~help:
               "The full page at phone, tablet and desktop width by default, painted as a visitor \
                leaves it after scrolling through, so content revealed on scroll shows. PNG, JPEG \
                or WebP by the file name's extension. A PDF gives every page as a reader's viewer \
                shows it, at 96 dpi (192 with --scale 2)."
             ~examples:
               [
                 "lfm tools shot page.html -o shots/";
                 "lfm tools shot plan-a4.pdf -o pages/";
                 "lfm tools shot https://example.com/ --width phone -o phone.png";
                 "lfm tools shot page.html --scroll -o frames/";
               ];
           act "images" "Responsive WebP images done right, with the <img> tag to paste"
             (Tools Images)
             ~args:
               [ pos ~optional:false ~many:true "input" "JPEG, PNG, WebP or GIF files, or folders" ]
             ~flags:[ out; shown_at; sizes ]
             ~help:
               "WebP widths at lfm's fixed quality, with EXIF orientation applied, colours in sRGB \
                and every piece of metadata stripped, never wider than the source. Prints an <img> \
                tag per image."
             ~examples:
               [
                 "lfm tools images hero.jpg -o public/img/";
                 "lfm tools images photos/ --sizes \"(min-width: 768px) 50vw, 100vw\" -o out/";
                 "lfm tools images avatar.png --width 96 -o out/";
               ];
           act "icons" "Every favicon from one logo, with the <head> tags to paste" (Tools Icons)
             ~args:[ pos ~optional:false "input" "an SVG, or a PNG of at least 512 px" ]
             ~flags:[ out; name ]
             ~help:
               "favicon.ico, icon.svg, the Apple touch icon, manifest icons and a maskable icon, \
                and the web app manifest."
             ~examples:
               [
                 "lfm tools icons logo.svg -o public/";
                 "lfm tools icons logo.png --name Acme -o public/";
               ];
           act "inspect" "DevTools for agents: boxes, computed styles, contrast, the first screen"
             (Tools Inspect)
             ~args:
               [
                 pos ~optional:false "input" "an .html file, a URL, or - for stdin";
                 pos "selector" "a CSS selector (default: what the first screen shows)";
               ]
             ~flags:[ named_widths; props; after; origin; base ]
             ~help:
               "Where each matching element is at each width, whether it shows on the first \
                screen, what it computes to, its contrast on the ground painted under it, and its \
                role and accessible name."
             ~examples:
               [
                 "lfm tools inspect page.html h1";
                 "lfm tools inspect https://example.com/ .cta --width phone,desktop";
                 "lfm tools inspect page.html .menu --after 1000";
                 "lfm tools inspect page.html";
               ];
         ])
      ~doc:
        "Each tool does one job end to end. lfm tools <tool> --help shows its flags and examples."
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

let flag_usage f =
  match (f.short, f.value) with
  | Some c, Some v -> Printf.sprintf " [-%c %s]" c v
  | Some c, None -> Printf.sprintf " [-%c]" c
  | None, Some v -> " [--" ^ f.long ^ " " ^ v ^ "]"
  | None, None -> " [--" ^ f.long ^ "]"

(* A command whose actions carry their own flags (lfm tools) is a battery: its usage names the
   actions, and each action has a usage of its own. *)
let battery c = List.exists (fun a -> a.aflags <> []) c.actions

(* Actions without arguments read as one choice (agent attach|detach); otherwise each form is its own
   alternative (skills [topic] | install [dir]). *)
let usage c =
  let b = Buffer.create 80 in
  Buffer.add_string b ("lfm " ^ c.name);
  (if battery c then
     Buffer.add_string b
       (" " ^ String.concat "|" (List.map (fun a -> a.word) c.actions) ^ " <input> …")
   else if c.default = None && List.for_all (fun a -> a.args = []) c.actions then (
     if c.actions <> [] then
       Buffer.add_string b (" " ^ String.concat "|" (List.map (fun a -> a.word) c.actions));
     Buffer.add_string b (positionals c.positionals))
   else
     let forms =
       (if c.default = None then [] else [ positionals c.positionals ])
       @ List.map (fun a -> " " ^ a.word ^ positionals a.args) c.actions
     in
     Buffer.add_string b (String.concat " |" forms));
  List.iter (fun f -> Buffer.add_string b (flag_usage f)) c.flags;
  Buffer.contents b

let action_usage c a =
  "lfm " ^ c.name ^ " " ^ a.word ^ positionals a.args
  ^ String.concat "" (List.map flag_usage (a.aflags @ c.flags))

let find_action c word = List.find_opt (fun a -> a.word = word) c.actions

let retired =
  [
    ("build", "compile"); ("serve", "dev"); ("doctor", "version"); ("help", "lfm <command> --help");
  ]

let%test "usage is generated from the spec" =
  match find "compile" with
  | Some c -> usage c = "lfm compile [target…] [--profile NAME] [--strict-warnings] [--json]"
  | None -> false

let%test "an action with arguments is its own form of the command" =
  match (find "skills", find "agent") with
  | Some s, Some a ->
      usage s
      = "lfm skills [topic] | install [dir] [--agents] [--claude] [--global] [--force] [--json]"
      && usage a
         = "lfm agent attach | detach | status | hook | wait [path] [--harness ID] [--pre] \
            [--stop] [--json]"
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
