(* lfm tools slop (rewrite/tools.md): whether prose shares the habits of generated text, for
   Markdown, text, HTML, URLs and stdin, with the passages that weigh most and the stock phrases.
   One call to each engine for every text. *)
open Lfm_base
module M = Lfm_lang.Machine

type doc = {
  name : string;
  lang : string;
  blocks : (string * int) array;  (** Each block's text and the line it starts on. *)
}

(* A text's blocks with their lines, and its language: as given, else the page's own, else told
   from the text. *)
let read ?lang (t : Input.text) =
  let from_blocks bs =
    Array.of_list (List.map (fun (b : Lfm_lang.Prose.block) -> (b.text, b.line)) bs)
  in
  let told blocks =
    match lang with
    | Some l -> Lfm_check.Copy_engine.language l ""
    | None ->
        Lfm_check.Copy_engine.language "" (String.concat " " (Array.to_list (Array.map fst blocks)))
  in
  match t.kind with
  | Markdown ->
      let blocks = from_blocks (Lfm_lang.Prose.of_markdown t.body) in
      { name = t.name; lang = told blocks; blocks }
  | Plain ->
      let blocks = from_blocks (Lfm_lang.Prose.of_text t.body) in
      { name = t.name; lang = told blocks; blocks }
  | Html -> (
      match
        Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = t.body; charset = None }) ]
      with
      | Ok [ ((), Ok d) ] ->
          let c = Lfm_check.Ctx.make (Lfm_check.Page.v ~file:t.name ~bytes:t.body d.nodes) in
          let page_lang, prose = Lfm_check.Site.prose c in
          let blocks =
            Array.of_list
              (List.map
                 (fun (text, (l : Diagnostic.location)) ->
                   (text, match l.at with Some p -> p.line | None -> 0))
                 prose)
          in
          {
            name = t.name;
            lang =
              (match lang with Some l -> Lfm_check.Copy_engine.language l "" | None -> page_lang);
            blocks;
          }
      | _ -> { name = t.name; lang = "any"; blocks = [||] })

let quote t =
  let t = String.trim t in
  Text.quote (if Utf8.length t > 60 then Utf8.sub t 0 57 ^ "…" else t)

let words_of (d : doc) = Array.fold_left (fun n (t, _) -> n + List.length (M.words t)) 0 d.blocks

(* 1,240 words: thousands grouped, as people read counts. *)
let thousands n =
  let s = string_of_int n in
  let l = String.length s in
  String.concat ","
    (List.rev
       (let rec go i acc =
          if i <= 0 then acc
          else go (i - 3) (String.sub s (max 0 (i - 3)) (i - max 0 (i - 3)) :: acc)
        in
        List.rev (go l [])))

let plural n one many = Printf.sprintf "%s %s" (thousands n) (if n = 1 then one else many)

let run ?lang ?max inputs =
  let t0 = Unix.gettimeofday () in
  let texts, errors = Input.texts inputs in
  let docs = List.map (read ?lang) texts in
  match M.analyze (List.map (fun d -> (d.lang, Array.to_list (Array.map fst d.blocks))) docs) with
  | Error e ->
      Tool.failed "tools slop"
        (errors
        @ [
            Rule.report Base_rules.internal
              ("copy.machine could not read the texts: " ^ e)
              ~fix:"Report this to lfm with the text.";
          ])
        ~next:"report it to lfm"
  | Ok results ->
      let threshold = match max with Some n -> Float.of_int n /. 100. | None -> 0.5 in
      let per =
        List.map2
          (fun d (r : M.analysis) ->
            let e = r.estimate in
            let flagged =
              e.scored && match max with Some _ -> e.score >= threshold | None -> e.likely
            in
            let line_of k = if k >= 0 && k < Array.length d.blocks then snd d.blocks.(k) else 0 in
            let text_of k = if k >= 0 && k < Array.length d.blocks then fst d.blocks.(k) else "" in
            let stock =
              match Lfm_check.Copy_engine.analyze ~lang:d.lang (Array.map fst d.blocks) with
              | Ok hits ->
                  List.map
                    (fun (h : Lfm_check.Copy_engine.hit) ->
                      (h.rule, (if h.phrase <> "" then h.phrase else h.text), line_of h.block))
                    hits
              | Error _ -> []
            in
            (d, r, flagged, line_of, text_of, stock))
          docs results
      in
      let one = match per with [ _ ] -> true | _ -> false in
      let body =
        List.concat_map
          (fun (d, (r : M.analysis), flagged, line_of, text_of, stock) ->
            let e = r.estimate in
            let words = words_of d in
            let head =
              if not e.scored then
                Printf.sprintf "%stoo short to estimate · %s · %s (an estimate needs %d)"
                  (if one then "" else d.name ^ "  ")
                  d.lang (plural words "word" "words") M.min_words
              else
                Printf.sprintf "%smachine-like %.0f (flags from %.0f) · %s · %s%s"
                  (if one then "" else d.name ^ "  ")
                  (e.score *. 100.) (threshold *. 100.) d.lang (plural words "word" "words")
                  (if flagged then " · reads as generated" else "")
            in
            let signals =
              if flagged && e.signals <> [] then
                [
                  "  signals   "
                  ^ String.concat "; " (List.map (fun (g : M.signal) -> g.detail) e.signals);
                ]
              else []
            in
            (* Strongest first: the passage whose removal lowers the score most. *)
            let passages =
              if flagged then
                List.mapi
                  (fun k (p : M.passage) ->
                    Printf.sprintf "  %s line %-4d %s"
                      (if k = 0 then "passages " else "         ")
                      (line_of p.paragraph)
                      (quote (text_of p.paragraph)))
                  r.passages
              else []
            in
            let shown = List.filteri (fun k _ -> k < 6) stock in
            let stock_line =
              match shown with
              | [] -> []
              | _ ->
                  [
                    ("  stock     "
                    ^ String.concat " · "
                        (List.map
                           (fun (rule, phrase, line) ->
                             Printf.sprintf "%s line %d (%s)" (quote phrase) line rule)
                           shown)
                    ^
                    if List.length stock > 6 then
                      Printf.sprintf " · and %d more" (List.length stock - 6)
                    else "");
                  ]
            in
            (head :: signals) @ passages @ stock_line)
          per
      in
      let flagged = List.filter (fun (_, _, f, _, _, _) -> f) per in
      let findings =
        errors
        @ List.map
            (fun ((d : doc), (r : M.analysis), _, line_of, _, _) ->
              let where =
                match r.passages with
                | p :: _ -> Diagnostic.file ~line:(line_of p.paragraph) d.name
                | [] -> Diagnostic.file d.name
              in
              Rule.report Tool_rules.slop ~at:where
                (Printf.sprintf "%s reads as generated: %.0f, where %.0f flags." d.name
                   (r.estimate.score *. 100.) (threshold *. 100.))
                ~fix:
                  (match r.passages with
                  | [] -> "Rewrite it in your own words, with facts only you know."
                  | ps ->
                      Printf.sprintf
                        "Rewrite the passages named above first (%s %s), in your own words and \
                         with facts only you know; keep the stock phrases out."
                        (if List.length ps = 1 then "line" else "lines")
                        (String.concat ", "
                           (List.map
                              (fun (p : M.passage) -> string_of_int (line_of p.paragraph))
                              ps))))
            flagged
      in
      let n = List.length per in
      let headline =
        Printf.sprintf "read %s in %.0f ms%s"
          (if one then match per with [ (d, _, _, _, _, _) ] -> d.name | _ -> ""
           else Printf.sprintf "%d texts" n)
          ((Unix.gettimeofday () -. t0) *. 1000.)
          (if one then ""
           else
             Printf.sprintf " · %d read%s as generated" (List.length flagged)
               (if List.length flagged = 1 then "s" else ""))
      in
      let next =
        if errors <> [] && per = [] then
          "give lfm tools slop Markdown, text or HTML files, a URL, or -"
        else if flagged <> [] then "rewrite the named passages and read again"
        else if List.for_all (fun (_, (r : M.analysis), _, _, _, _) -> not r.estimate.scored) per
        then "give it 150 words of running prose or more for an estimate"
        else "nothing reads as generated"
      in
      let data =
        [
          ( "texts",
            `List
              (List.map
                 (fun ((d : doc), (r : M.analysis), flagged, line_of, text_of, stock) ->
                   let e = r.estimate in
                   `Assoc
                     [
                       ("name", `String d.name);
                       ("language", `String d.lang);
                       ("words", `Int (words_of d));
                       ("scored", `Bool e.scored);
                       ( "score",
                         if e.scored then `Int (Float.to_int (Float.round (e.score *. 100.)))
                         else `Null );
                       ("flagged", `Bool flagged);
                       ( "signals",
                         `List
                           (List.map
                              (fun (g : M.signal) -> `String g.detail)
                              (if e.scored then e.signals else [])) );
                       ( "passages",
                         `List
                           (List.map
                              (fun (p : M.passage) ->
                                `Assoc
                                  [
                                    ("line", `Int (line_of p.paragraph));
                                    ("text", `String (text_of p.paragraph));
                                  ])
                              r.passages) );
                       ( "stock",
                         `List
                           (List.map
                              (fun (rule, phrase, line) ->
                                `Assoc
                                  [
                                    ("rule", `String rule);
                                    ("phrase", `String phrase);
                                    ("line", `Int line);
                                  ])
                              stock) );
                     ])
                 per) );
        ]
      in
      Tool.make ~body (Report.make "tools slop" ~headline ~findings ~data ~next)

(* ── Tests ── *)

let%fixture generated =
  "In today's fast-paced digital world, effective collaboration is more important than ever. Teams \
   need tools that streamline their workflows, empower every member, and foster a culture of \
   seamless communication. That's where our platform comes in.\n\n\
   Our innovative solution is designed to transform the way your team works together. With \
   intuitive features and a user-friendly interface, it helps you stay organized, focused, and \
   productive. Whether you're managing complex projects or coordinating daily tasks, our platform \
   has you covered.\n\n\
   It's not just a tool — it's a game-changer for modern teams. By centralizing communication, task \
   management, and file sharing in one place, it eliminates the friction that slows teams down. The \
   result? Faster decisions, clearer priorities, and a more engaged workforce.\n\n\
   Moreover, our platform integrates effortlessly with the tools you already use. From calendars to \
   cloud storage, everything works together seamlessly, so you can focus on what truly matters: \
   delivering exceptional results. Additionally, robust security features ensure your data remains \
   protected at every step.\n\n\
   Ready to elevate your team's performance? Join thousands of forward-thinking organizations that \
   have already embraced a smarter way to work. Experience the difference today and unlock the power \
   of true collaboration. Your journey to unparalleled productivity starts here.\n"
[@@ocamlformat "disable"]

let%fixture in_dir files f =
  Lfm_testkit.with_temp_dir "lfm-tools-slop" (fun dir ->
      List.iter
        (fun (name, body) ->
          Out_channel.with_open_bin (Filename.concat dir name) (fun oc -> output_string oc body))
        files;
      f (fun name -> Filename.concat dir name))

let%test
    "generated copy flags with its signals, passages by line and stock phrases; a short note does \
     not [budget 200ms: three texts estimated]" =
  in_dir
    [
      ("ai.md", "# Title\n\n" ^ generated);
      ("note.txt", "Back on Tuesday, the key is under the mat.");
    ]
    (fun path ->
      let t = run [ path "ai.md"; path "note.txt"; path "missing.md" ] in
      let ids = List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) t.report.findings in
      List.sort compare ids = [ "tools.input"; "tools.slop" ]
      && List.exists
           (fun l -> Text.contains l "machine-like" && Text.contains l "reads as generated")
           t.body
      && List.exists (fun l -> Text.contains l "passages  line 3") t.body
      && List.exists (fun l -> Text.contains l "\"game-changer\" line 7 (copy.tells)") t.body
      && List.exists (fun l -> Text.contains l "too short to estimate") t.body)

let%test "an HTML page is read as its running prose, at the lines it stands on, in its language" =
  in_dir
    [
      ( "p.html",
        "<!doctype html><html lang=de>\n\
         <head><title>T</title></head>\n\
         <body>\n\
         <nav>Start Preise</nav>\n\
         <main>\n\
         <p>Die Feier ist nicht weit, und wir haben auch einen Tisch für dich.</p>\n\
         </main></body></html>" );
    ]
    (fun path ->
      let docs = List.map (read ?lang:None) (fst (Input.texts [ path "p.html" ])) in
      match docs with
      | [ d ] ->
          d.lang = "de"
          && Array.exists (fun (t, line) -> line = 6 && Text.contains t "Die Feier") d.blocks
      | _ -> false)

let%test "counts read in thousands" =
  thousands 1240 = "1,240" && thousands 12 = "12" && thousands 1000000 = "1,000,000"
