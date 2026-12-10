let alpha c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
let digit c = c >= '0' && c <= '9'
let alnum c = alpha c || digit c
let all p s = s <> "" && String.for_all p s
let len_in a b s = String.length s >= a && String.length s <= b

(* Irregular and regular grandfathered tags, still valid. *)
let grandfathered =
  [
    "en-gb-oed"; "i-ami"; "i-bnn"; "i-default"; "i-enochian"; "i-hak"; "i-klingon"; "i-lux";
    "i-mingo"; "i-navajo"; "i-pwn"; "i-tao"; "i-tay"; "i-tsu"; "sgn-be-fr"; "sgn-be-nl";
    "sgn-ch-de"; "art-lojban"; "cel-gaulish"; "no-bok"; "no-nyn"; "zh-guoyu"; "zh-hakka";
    "zh-min"; "zh-min-nan"; "zh-xiang";
  ]
[@@ocamlformat "disable"]

let private_use = function
  | x :: rest ->
      (x = "x" || x = "X") && rest <> [] && List.for_all (fun s -> len_in 1 8 s && all alnum s) rest
  | [] -> false

let well_formed tag =
  if List.mem (String.lowercase_ascii tag) grandfathered then true
  else
    let parts = String.split_on_char '-' tag in
    if private_use parts then true
    else
      match parts with
      | lang :: rest when len_in 2 3 lang && all alpha lang ->
          (* Up to three extended language subtags, then script, region, variants, extensions,
             private use, each in its place. *)
          let rec extlang n = function
            | s :: rest when n < 3 && String.length s = 3 && all alpha s -> extlang (n + 1) rest
            | l -> script l
          and script = function
            | s :: rest when String.length s = 4 && all alpha s -> region rest
            | l -> region l
          and region = function
            | s :: rest
              when (String.length s = 2 && all alpha s) || (String.length s = 3 && all digit s) ->
                variants rest
            | l -> variants l
          and variants = function
            | s :: rest
              when (len_in 5 8 s && all alnum s)
                   || (String.length s = 4 && digit s.[0] && all alnum s) ->
                variants rest
            | l -> extensions l
          and extensions = function
            | [] -> true
            | single :: rest
              when String.length single = 1 && alnum single.[0] && single <> "x" && single <> "X" ->
                let rec subtags seen = function
                  | s :: rest when len_in 2 8 s && all alnum s -> subtags true rest
                  | l -> seen && extensions l
                in
                subtags false rest
            | l -> private_use l
          in
          extlang 0 rest
      | _ -> false

let%test "well-formed tags pass; names, underscores and misplaced subtags do not" =
  List.for_all well_formed
    [
      "en";
      "de-AT";
      "zh-Hant-TW";
      "sr-Latn";
      "es-419";
      "en-US-x-twain";
      "de-CH-1996";
      "x-private";
      "i-klingon";
      "zh-yue-HK";
      "en-a-bbb-x-a";
      "sl-rozaj-biske";
    ]
  && not
       (List.exists well_formed
          [
            "";
            "english";
            "en_US";
            "en-";
            "-en";
            "e";
            "en-US-";
            "en-a";
            "en-x";
            "de-AT-Latn";
            "en US";
            "123";
            "en-a-b";
          ])
