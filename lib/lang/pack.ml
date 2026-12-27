include Lfm_vocab.Pack

(* Dune emits immutable constants. A lookup touches only the requested language. *)
let languages = List.map fst Pack_data.files
let find tag = List.assoc_opt (Lfm_base.Lang_tag.primary tag) Pack_data.files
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
  | None -> List.concat_map (fun (_, p) -> own p section) Pack_data.files

(* The boundaries take no characters, so neighbouring matches all count. *)
let words alternatives = {|\b{start-half}(?:|} ^ String.concat "|" alternatives ^ {|)\b{end-half}|}

let pattern section alternatives =
  let any = String.concat "|" alternatives in
  match section with
  | "actions" | "popular" -> {|^(?:|} ^ any ^ {|)$|}
  | "photo-to-come" -> {|^[(\[]?(?:|} ^ any ^ ")"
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

let%test "the generated pack data matches every source file in order" =
  let read lang =
    let text = Lfm_base.Fs.read_exn ("data/pack/" ^ lang ^ ".txt") in
    (lang, parse lang text)
  in
  Pack_data.files = List.map read languages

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
