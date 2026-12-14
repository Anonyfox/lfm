(* The copy engine in process: the first call of a process (the language's patterns compiled) and
   later ones over a page of copy, per language. Prints medians in milliseconds.

     copy_loop            each language, warm, and one without a pack (ja)
     copy_loop cold LANG  the first call alone, in a fresh process *)
let paragraphs =
  [
    ( "en",
      "On day %d we tested the oven again and it ran hot, so the loaves came out darker than we \
       wanted. We lowered the heat by ten degrees, gave the dough a longer proof, and asked the \
       neighbours what they thought of the crust before we changed anything else." );
    ( "de",
      "Am Tag %d haben wir den Ofen wieder getestet, und er lief zu heiß, also kamen die Laibe \
       dunkler heraus als gewollt. Wir haben die Hitze um zehn Grad gesenkt, dem Teig mehr Zeit \
       gegeben und die Nachbarn nach der Kruste gefragt, bevor wir etwas anderes änderten." );
    ( "fr",
      "Le jour %d, nous avons encore testé le four et il chauffait trop, donc les pains sont \
       sortis plus foncés que prévu. Nous avons baissé la chaleur de dix degrés, laissé lever la \
       pâte plus longtemps et demandé aux voisins ce qu'ils pensaient de la croûte avant de \
       changer autre chose." );
    ( "pl",
      "Dnia %d znowu sprawdziliśmy piec i grzał za mocno, więc bochenki wyszły ciemniejsze, niż \
       chcieliśmy. Obniżyliśmy temperaturę o dziesięć stopni, dłużej trzymaliśmy ciasto i \
       zapytaliśmy sąsiadów o skórkę, zanim zmieniliśmy cokolwiek innego." );
  ]

(* A language without a pack ("ja") reads the English page: every pack's words run on it. *)
let page lang =
  let p = Option.value ~default:(List.assoc "en" paragraphs) (List.assoc_opt lang paragraphs) in
  Array.init 14 (fun i -> Printf.sprintf (Scanf.format_from_string p "%d") (i + 1))

let time f =
  let t = Unix.gettimeofday () in
  ignore (f ());
  (Unix.gettimeofday () -. t) *. 1000.

let median l =
  let a = Array.of_list l in
  Array.sort compare a;
  a.(Array.length a / 2)

let analyze lang = Lfm_check.Copy_engine.analyze ~lang (page lang)

let () =
  match Array.to_list Sys.argv with
  | [ _; "cold"; lang ] -> Printf.printf "cold %s: %.2f ms\n" lang (time (fun () -> analyze lang))
  | _ ->
      List.iter
        (fun (lang, _) ->
          ignore (analyze lang);
          Printf.printf "%s, 14 paragraphs (about 700 words): %.3f ms\n" lang
            (median (List.init 50 (fun _ -> time (fun () -> analyze lang)))))
        (paragraphs @ [ ("ja", "") ])
