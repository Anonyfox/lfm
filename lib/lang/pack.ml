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

(* A hook needs no vocabularies. Load only the languages a check asks for. *)
let languages = List.map fst Pack_data.files
let load = Once.table (fun lang -> Option.map (parse lang) (List.assoc_opt lang Pack_data.files))

let find tag =
  let lang = Lfm_base.Lang_tag.primary tag in
  if List.mem lang languages then load lang else None

let all () = List.map (fun lang -> (lang, Option.get (load lang))) languages
let known tag = Option.is_some (find tag)
let raw (p : t) section = List.map (fun e -> e.entry) (List.assoc section p)

(* [{who}] in a proof claim: a count and who is counted ("10,000+ teams", "über 500 Kunden"). *)
let who p =
  {|[0-9]+(?:[ .,][0-9]{3})*(?:[.,][0-9]+)?\s?(?:k|m|tys\.|mln)?\+?\s?(?:|}
  ^ String.concat "|" (raw p "proof-nouns")
  ^ ")"

let expand p section entry =
  if section <> "proof" then entry
  else
    match Lfm_base.Text.find entry "{who}" with
    | None -> entry
    | Some i -> String.sub entry 0 i ^ who p ^ String.sub entry (i + 5) (String.length entry - i - 5)

let own p section = List.map (expand p section) (raw p section)

let entries ~lang section =
  if not (List.mem section sections) then invalid_arg ("Pack: no section [" ^ section ^ "]");
  match find lang with
  | Some p -> own p section
  | None -> List.concat_map (fun (_, p) -> own p section) (all ())

(* The boundaries take no characters, so neighbouring matches all count. *)
let words alternatives = {|\b{start-half}(?:|} ^ String.concat "|" alternatives ^ {|)\b{end-half}|}

let pattern section alternatives =
  let any = String.concat "|" alternatives in
  match section with
  | "actions" | "popular" -> {|^(?:|} ^ any ^ {|)$|}
  | "badge" -> words [ "^(?:" ^ any ^ ")" ]
  | "adjective" -> {|\b\p{L}+(?:|} ^ any ^ {|)\b|}
  | _ -> words alternatives

let examples tag section =
  match find tag with
  | None -> []
  | Some p -> List.map (fun e -> { e with entry = expand p section e.entry }) (List.assoc section p)

(* ── Tests: every entry against its own examples, through the folded matcher the rules use ── *)

(* Every case is judged, so a failing run names them all. *)
let%fixture every f l = List.fold_left (fun ok x -> f x && ok) true l

let%test
    "the eight languages, each with every section, each section with text it must and must not \
     match" =
  languages = [ "de"; "en"; "es"; "fr"; "it"; "nl"; "pl"; "pt" ]
  && every
       (fun lang ->
         every
           (fun s ->
             let es = examples lang s in
             let ok =
               es <> []
               && List.exists (fun e -> e.matches <> []) es
               && List.exists (fun e -> e.misses <> []) es
             in
             if not ok then Printf.eprintf "pack %s [%s]: no entry, or no + or - example\n" lang s;
             ok)
           sections)
       languages

let%test
    "every entry folds to ASCII, matches its + text and not its - text [budget 300ms: every entry \
     of eight languages compiled]" =
  every
    (fun lang ->
      every
        (fun section ->
          let es = Array.of_list (examples lang section) in
          let ps = Array.to_list (Array.map (fun e -> pattern section [ e.entry ]) es) in
          let folded = Fold.patterns ps in
          match Fold.refused folded with
          | _ :: _ as why ->
              List.iter (Printf.eprintf "pack %s [%s]: %s\n" lang section) why;
              false
          | [] -> (
              (* One scan per section: every entry over every example, each read at its own. *)
              let cases =
                List.concat
                  (List.mapi
                     (fun k e ->
                       List.map (fun t -> (k, true, t)) e.matches
                       @ List.map (fun t -> (k, false, t)) e.misses)
                     (Array.to_list es))
              in
              match Fold.scan folded (List.map (fun (_, _, t) -> t) cases) with
              | Error e -> failwith e
              | Ok r ->
                  every Fun.id
                    (List.mapi
                       (fun i (k, expect, text) ->
                         let hit =
                           match r.(k) with
                           | Ok per -> per.(i) <> []
                           | Error e -> failwith ("Pack: a pattern does not compile: " ^ e)
                         in
                         if hit <> expect then
                           Printf.eprintf "pack %s [%s] %S %s %S\n" lang section es.(k).entry
                             (if expect then "misses" else "matches")
                             text;
                         hit = expect)
                       cases)))
        sections)
    languages

let%test "a language without a pack reads every language's section" =
  entries ~lang:"ja" "hype" = List.concat_map (fun l -> entries ~lang:l "hype") languages
  && entries ~lang:"de-AT" "hype" = entries ~lang:"de" "hype"
  && every
       (fun l ->
         not (List.exists (fun e -> Lfm_base.Text.contains e "{who}") (entries ~lang:l "proof")))
       languages
