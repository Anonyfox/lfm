(* copy.machine in process: the first call (the language's references built) and later ones, for a
   page and a chapter. Prints medians in milliseconds. *)
let paragraph i =
  Printf.sprintf
    "On day %d we tested the oven again and it ran hot, so the loaves came out darker than we \
     wanted. We lowered the heat by ten degrees, gave the dough a longer proof, and asked the \
     neighbours what they thought of the crust before we changed anything else."
    i

let text words = List.init (words / 50) paragraph

let time f =
  let t = Unix.gettimeofday () in
  ignore (f ());
  (Unix.gettimeofday () -. t) *. 1000.

let median l =
  let a = Array.of_list l in
  Array.sort compare a;
  a.(Array.length a / 2)

(* A fresh process per cold measurement: [cold regex] compiles the English patterns, [cold
   references] builds the English reference tables, [cold all] does both through one estimate. *)
let cold what =
  let paras = text 700 in
  let l = Option.get (Lfm_lang.Machine_lang.find "en") in
  let ms =
    match what with
    | "regex" -> time (fun () -> Lfm_native.Regex.scan [ l.habits; l.gaps; l.participle ] paras)
    | "copy" -> time (fun () -> Lfm_native.Regex.scan Lfm_check.Copy_engine.patterns [ "a text" ])
    | "copy-plain" ->
        let strip p =
          if String.starts_with ~prefix:"(?i)" p then String.sub p 4 (String.length p - 4) else p
        in
        time (fun () ->
            Lfm_native.Regex.scan (List.map strip Lfm_check.Copy_engine.patterns) [ "a text" ])
    | "habits-plain" ->
        let strip p = Str.global_replace (Str.regexp_string "(?i)") "" p in
        time (fun () ->
            Lfm_native.Regex.scan (List.map strip [ l.habits; l.gaps; l.participle ]) paras)
    | "references" ->
        time (fun () -> Lfm_native.Predict.measure [ { paragraphs = paras; lang = Some "en" } ])
    | _ -> time (fun () -> Lfm_lang.Machine.analyze [ ("en", paras) ])
  in
  Printf.printf "cold %s: %.2f ms\n" what ms

let () =
  if Array.length Sys.argv = 3 && Sys.argv.(1) = "cold" then (
    cold Sys.argv.(2);
    exit 0);
  if Array.length Sys.argv = 2 && Sys.argv.(1) = "styled" then (
    (* The design test's page: parse, style, the design checks, each timed, five times. *)
    let card = "<div class=f><svg viewBox=\"0 0 1 1\"></svg><h3>T</h3><p>x</p></div>" in
    let html = "<div class=g>" ^ card ^ card ^ card ^ "</div>" in
    for i = 1 to 5 do
      let t0 = Unix.gettimeofday () in
      let doc =
        match
          Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = html; charset = Some "utf-8" }) ]
        with
        | Ok [ ((), Ok d) ] -> d
        | _ -> failwith "parse"
      in
      let t1 = Unix.gettimeofday () in
      let styles =
        match
          Lfm_native.Style.compute ~files:[] ~props:Lfm_check.Styles.names
            [ ((), { Lfm_native.Style.html; base = "https://x.dev/" }) ]
        with
        | Ok [ ((), Ok s) ] -> s
        | _ -> failwith "style"
      in
      let t2 = Unix.gettimeofday () in
      ignore
        (Lfm_check.Engine.run
           (Lfm_check.Engine.plan Lfm_check.Design_rules.checks)
           (Lfm_check.Page.v ~styles ~file:"p" ~bytes:html doc.nodes));
      let t3 = Unix.gettimeofday () in
      Printf.printf "run %d: parse %.2f  style %.2f  checks %.2f ms\n" i
        ((t1 -. t0) *. 1e3)
        ((t2 -. t1) *. 1e3)
        ((t3 -. t2) *. 1e3)
    done;
    exit 0);
  if Array.length Sys.argv = 2 && Sys.argv.(1) = "patterns" then (
    List.iter print_endline Lfm_check.Copy_engine.patterns;
    exit 0);
  let page = [ ("en", text 700) ] and chapter = [ ("en", text 2400) ] in
  let cold = time (fun () -> Lfm_lang.Machine.analyze page) in
  let runs f = median (List.init 30 (fun _ -> time f)) in
  Printf.printf "first call (references built): %.2f ms\n" cold;
  Printf.printf "page, 700 words:               %.2f ms\n"
    (runs (fun () -> Lfm_lang.Machine.analyze page));
  Printf.printf "chapter, 2400 words:           %.2f ms\n"
    (runs (fun () -> Lfm_lang.Machine.analyze chapter));
  let paras = List.concat_map snd page in
  Printf.printf "  measure only (page):          %.2f ms\n"
    (runs (fun () -> Lfm_lang.Machine.measure page));
  Printf.printf "  regex scan only (page):       %.2f ms\n"
    (runs (fun () ->
         let l = Option.get (Lfm_lang.Machine_lang.find "en") in
         Lfm_native.Regex.scan [ l.habits; l.gaps; l.participle ] paras));
  Printf.printf "  predict only, no refs (page): %.2f ms\n"
    (runs (fun () -> Lfm_native.Predict.measure [ { paragraphs = paras; lang = None } ]));
  Printf.printf "short page, 80 words:          %.2f ms\n"
    (runs (fun () -> Lfm_lang.Machine.analyze [ ("de", text 80) ]))
