module P = Lfm_office.Paper

type t = { key : string; lang : string; paper : P.t }

let make ~lang (paper : P.t) = { key = lang ^ "-" ^ paper.key; lang; paper }

let all ~langs ~papers =
  List.concat_map
    (fun lang ->
      let keys = match List.assoc_opt lang papers with Some ks -> ks | None -> P.defaults lang in
      List.filter_map (fun k -> Option.map (make ~lang) (P.find k)) keys)
    (List.sort_uniq compare langs)

let label e = String.uppercase_ascii e.lang ^ " \xc2\xb7 " ^ e.paper.label

let%test
    "English prints on Letter and A4 by default, German on A4; a language's papers replace its own"
    =
  List.map (fun e -> e.key) (all ~langs:[ "de"; "en" ] ~papers:[])
  = [ "de-a4"; "en-letter"; "en-a4" ]
  && List.map (fun e -> e.key) (all ~langs:[ "de"; "en" ] ~papers:[ ("en", [ "letter"; "b5" ]) ])
     = [ "de-a4"; "en-letter" ]
  && label (make ~lang:"en" P.letter) = "EN \xc2\xb7 US Letter"
