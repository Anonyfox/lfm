open Lfm_base
module Verdict = Lfm_agent.Verdict
module Sessions = Lfm_agent.Sessions
(* ── The terminal ── *)

let clock () =
  let tm = Unix.localtime (Unix.time ()) in
  Printf.sprintf "%02d:%02d:%02d" tm.tm_hour tm.tm_min tm.tm_sec

(* Paths and messages from the site, as one terminal line: nothing in them can steer the terminal,
   and a line break would throw off the pinned region's line count. *)
let shown s = String.map (fun c -> if c = '\n' then ' ' else c) (Lfm_tty.Tty.printable s)

let what_changed root paths =
  match
    List.map (fun p -> if Fs.is_under ~dir:root p then Fs.relative ~base:root p else p) paths
  with
  | [] -> "nothing"
  | [ one ] -> shown one
  | first :: rest -> Printf.sprintf "%s and %d more" (shown first) (List.length rest)

let line ~browsers ~root ~writes (c : Preview.change) (v : Verdict.t) =
  let paths = List.map Lfm_agent.Windows.file writes |> List.sort_uniq compare in
  let target =
    match c.reload @ c.css with
    | [] -> "no page changed"
    | [ "/" ] -> "index"
    | [ p ] -> String.sub p 1 (String.length p - 2)
    | pages -> Human.plural (List.length pages) "page"
  in
  let reloaded = List.length (List.filter (fun p -> List.mem (Preview.url p) c.reload) browsers) in
  let result =
    String.concat " · "
      (List.filter (( <> ) "")
         [
           shown target;
           (if c.css = [] then "" else "css swapped");
           (if reloaded = 0 then "" else "reloaded " ^ Human.plural reloaded "browser");
           Printf.sprintf "%.0f ms" v.ms;
           (if Verdict.errors v = 0 then "" else Human.plural (Verdict.errors v) "error");
         ])
  in
  Printf.sprintf "%s  %s (%s) → %s" (clock ()) (what_changed root paths)
    (shown (Sessions.authors writes))
    result

(* ── The terminal: what is open now, pinned below the log ── *)

(* Each error on a line of its own, then how many there are and where all of them are listed. *)
let pinned ?sessions ~url caps root (v : Verdict.t) =
  let module T = Lfm_tty.Tty in
  let errors = List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) v.findings in
  let e = List.length errors and w = Verdict.warnings v in
  if e = 0 && w = 0 then []
  else
    let where (d : Diagnostic.t) =
      match d.location with
      | Some { file; at } -> (
          let f = if Fs.is_under ~dir:root file then Fs.relative ~base:root file else file in
          match at with Some p -> Printf.sprintf "%s:%d" f p.line | None -> f)
      | None -> ""
    in
    let plural = Human.plural in
    T.styled caps T.Dim (String.concat "" (List.init 40 (fun _ -> "\xe2\x94\x80")))
    :: List.map
         (fun (d : Diagnostic.t) ->
           String.concat "  "
             (List.filter (( <> ) "")
                [
                  T.styled caps T.Red "error";
                  Rule_id.to_string d.rule;
                  shown (where d);
                  shown d.message;
                  Option.fold ~none:"" ~some:(fun t -> "(" ^ shown (Sessions.by t d) ^ ")") sessions;
                ]))
         (List.filteri (fun i _ -> i < 5) errors)
    @ [
        String.concat " \xc2\xb7 "
          (List.filter (( <> ) "")
             [
               (if e > 5 then Printf.sprintf "+%d more" (e - 5) else "");
               (if e > 0 then plural e "error" else "");
               (if w > 0 then T.styled caps T.Yellow (plural w "warning") else "");
               T.styled caps T.Dim (url ^ "/_dev/ lists them");
             ]);
      ]

let header ~products url (v : Verdict.t) =
  Printf.sprintf "lfm dev  %s  ·  %d page%s%s  ·  compiled in %.0f ms%s" url v.pages
    (if v.pages = 1 then "" else "s")
    (if products = 0 then "" else " · " ^ Human.plural products "deliverable")
    v.ms
    (match Verdict.errors v with 0 -> "" | n -> Printf.sprintf "  ·  %s" (Human.plural n "error"))

(* ── Tests ── *)

let%test "the pinned lines: each error with its place, then the counts and where all are listed" =
  let at file line = Some { Diagnostic.file; at = Some { line; column = 1 } } in
  let finding severity rule location message =
    { Diagnostic.rule = Rule_id.v rule; severity; location; message; fix = "f" }
  in
  let v findings =
    {
      Verdict.digest = "d";
      pages = 1;
      ms = 1.;
      findings;
      published = false;
      time = 0.;
      next = "";
      progress = "";
      unfinished = "";
      scores = [];
    }
  in
  let caps = Lfm_tty.Tty.plain in
  let lines =
    pinned ~url:"http://127.0.0.1:8080" caps "/site"
      (v
         [
           finding Severity.Error "html.syntax" (at "/site/pricing/page.html" 88)
             "A link holds a link.";
           finding Severity.Warning "copy.machine" (at "/site/page.html" 3) "Reads as generated.";
         ])
  in
  List.tl lines
  = [
      "error  html.syntax  pricing/page.html:88  A link holds a link.";
      "1 error \xc2\xb7 1 warning \xc2\xb7 http://127.0.0.1:8080/_dev/ lists them";
    ]
  && pinned ~url:"u" caps "/site" (v []) = []
