(* The packs live in data/pack/<lang>.txt, in sections; en.txt says what each holds. *)

let sections =
  [
    "reveal";
    "reveal-except";
    "negation";
    "superlative";
    "hype";
    "food";
    "benefit";
    "adjective";
    "conjunction";
    "subordinator";
    "population";
    "percent";
    "sources";
    "actions";
    "sections/how-it-works";
    "sections/testimonials";
    "sections/pricing";
    "sections/faq";
    "proof";
    "proof-nouns";
    "badge";
    "popular";
    "hedges";
    "people";
    "product";
    "places";
    "photo-to-come";
  ]

type example = { entry : string; matches : string list; misses : string list }
type t = (string * example list) list

(* A section's header: a name of letters, hyphens and slashes in brackets; an entry may open with a
   bracket of its own ([0-9]+ ...). *)
let header l =
  let n = String.length l in
  n > 2
  && l.[0] = '['
  && l.[n - 1] = ']'
  && String.for_all (fun c -> (c >= 'a' && c <= 'z') || c = '-' || c = '/') (String.sub l 1 (n - 2))

let parse lang text =
  let fail line why = invalid_arg (Printf.sprintf "Pack %s, line %d: %s" lang line why) in
  (* Sections and entries newest first while reading. *)
  let close = function
    | Some e -> Some { e with matches = List.rev e.matches; misses = List.rev e.misses }
    | None -> None
  in
  let rec go n section entry acc = function
    | [] -> List.rev (add section entry acc)
    | line :: rest -> (
        let l = String.trim line in
        let next = go (n + 1) in
        if l = "" || l.[0] = '#' then next section entry acc rest
        else if header l then begin
          let name = String.sub l 1 (String.length l - 2) in
          if not (List.mem name sections) then fail n ("no section [" ^ name ^ "]");
          if List.mem_assoc name acc || section = name then fail n ("[" ^ name ^ "] twice");
          next name None (add section entry acc) rest
        end
        else
          match (section, entry, String.length l >= 2 && l.[1] = ' ', l.[0]) with
          | "", _, _, _ -> fail n "an entry before the first section"
          | _, Some e, true, '+' ->
              next section
                (Some { e with matches = String.sub l 2 (String.length l - 2) :: e.matches })
                acc rest
          | _, Some e, true, '-' ->
              next section
                (Some { e with misses = String.sub l 2 (String.length l - 2) :: e.misses })
                acc rest
          | _, None, true, ('+' | '-') -> fail n "an example before the first entry"
          | _ ->
              let acc = add section entry acc in
              next section (Some { entry = l; matches = []; misses = [] }) acc rest)
  and add section entry acc =
    match close entry with
    | None -> acc
    | Some e ->
        let others = Option.value ~default:[] (List.assoc_opt section acc) in
        (section, e :: others) :: List.remove_assoc section acc
  in
  let read = go 1 "" None [] (String.split_on_char '\n' text) in
  List.map (fun s -> (s, List.rev (Option.value ~default:[] (List.assoc_opt s read)))) sections
