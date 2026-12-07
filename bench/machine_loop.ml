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
  let refs =
    Some
      {
        Lfm_native.Predict.key = "en";
        texts =
          List.filter_map
            (fun k -> List.assoc_opt (k ^ "-en.txt") Lfm_lang.References.files)
            [ "generic"; "current"; "human" ];
      }
  in
  let ms =
    match what with
    | "regex" -> time (fun () -> Lfm_native.Regex.scan [ l.habits; l.gaps; l.participle ] paras)
    | "references" ->
        time (fun () -> Lfm_native.Predict.measure [ { paragraphs = paras; references = refs } ])
    | _ -> time (fun () -> Lfm_lang.Machine.analyze [ ("en", paras) ])
  in
  Printf.printf "cold %s: %.2f ms\n" what ms

let () =
  if Array.length Sys.argv = 3 && Sys.argv.(1) = "cold" then (
    cold Sys.argv.(2);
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
    (runs (fun () -> Lfm_native.Predict.measure [ { paragraphs = paras; references = None } ]));
  Printf.printf "short page, 80 words:          %.2f ms\n"
    (runs (fun () -> Lfm_lang.Machine.analyze [ ("de", text 80) ]))
