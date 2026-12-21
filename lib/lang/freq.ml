open Lfm_base

let languages = List.sort compare (List.map fst Freq_data.files)
let%fixture floor () = 3.0

let attribution =
  "word frequencies: wordfreq 3.2.0 by Robyn Speer (with SUBTLEX by Marc Brysbaert et al., freely \
   available), CC BY-SA 4.0 https://creativecommons.org/licenses/by-sa/4.0/, converted to text by \
   lfm"

(* A language's list, read on first use: each line is a frequency in centibels, a tab and the
   words listed at it, most frequent first, so a word listed twice keeps its first. *)
let rec next data c i e =
  if i < e && String.unsafe_get data i <> c then next data c (i + 1) e else i

let parse data =
  (* Words are fewer than the spaces and line breaks between them. *)
  let gaps = String.fold_left (fun k c -> if c = ' ' || c = '\n' then k + 1 else k) 0 data in
  let words = Lexicon.create ~words:gaps data and n = String.length data in
  let i = ref 0 in
  while !i < n do
    let e = next data '\n' !i n in
    let tab = next data '\t' !i e in
    if data.[!i] <> '#' && tab < e then begin
      let cb = int_of_string (String.sub data !i (tab - !i)) in
      let j = ref (tab + 1) in
      while !j < e do
        let k = next data ' ' !j e in
        if k > !j then Lexicon.add words ~keep:`First !j (k - !j) cb;
        j := k + 1
      done
    end;
    i := e + 1
  done;
  words

let table = Once.table (fun lang -> Option.map parse (List.assoc_opt lang Freq_data.files))

(* The list as a hash table, read as before the lexicon: the oracle of the test below. *)
let%fixture parsed_as_before data =
  let words = Hashtbl.create 50_000 in
  List.iter
    (fun line ->
      if line <> "" && line.[0] <> '#' then
        match String.index_opt line '\t' with
        | None -> ()
        | Some tab ->
            let cb = int_of_string (String.sub line 0 tab) in
            List.iter
              (fun w -> if w <> "" && not (Hashtbl.mem words w) then Hashtbl.add words w cb)
              (String.split_on_char ' ' (String.sub line (tab + 1) (String.length line - tab - 1))))
    (String.split_on_char '\n' data);
  words

let digit c = c >= '0' && c <= '9'

(* ASCII without capitals or digits: nothing for normalise to change. *)
let rec plain w i =
  i >= String.length w
  ||
  let c = String.unsafe_get w i in
  c < '\x80' && (c < 'A' || c > 'Z') && (not (digit c)) && plain w (i + 1)

let normalise_changed w =
  let w = Split.normalise w in
  (* wordfreq case-folds: "straße" is listed as "strasse". *)
  let w = if Text.contains w "\xc3\x9f" then Text.replace_all w ~sub:"\xc3\x9f" ~by:"ss" else w in
  if String.exists digit w then String.map (fun c -> if digit c then '0' else c) w else w

let normalise w = if plain w 0 then w else normalise_changed w

let zipf_normal ~lang w =
  match table lang with
  | None -> None
  | Some t -> (
      match Lexicon.find t w with -1 -> None | cb -> Some (9. -. (float_of_int cb /. 100.)))

let zipf ~lang w = zipf_normal ~lang (normalise w)

(* ── Tests ── *)

let%test
    "every language's lexicon holds the words and centibels the hash table held [budget 300ms: \
     eight lists read both ways]" =
  List.for_all
    (fun (_, data) ->
      let t = parse data and h = parsed_as_before data in
      Lexicon.length t = Hashtbl.length h
      && Hashtbl.fold (fun w cb ok -> ok && Lexicon.find t w = cb) h true)
    Freq_data.files

let%test "the eight languages, common words high, rare words absent" =
  languages = [ "de"; "en"; "es"; "fr"; "it"; "nl"; "pl"; "pt" ]
  && (match zipf ~lang:"de" "Die" with Some z -> z > 7. | None -> false)
  && (match zipf ~lang:"en" "the" with Some z -> z > 7. | None -> false)
  && (match (zipf ~lang:"en" "house", zipf ~lang:"en" "abridged") with
    | Some a, Some b -> a > b && b >= floor ()
    | _ -> false)
  && zipf ~lang:"en" "qzxwvj" = None
  && zipf ~lang:"xx" "the" = None

let%test "sharp s is looked up case-folded, as wordfreq lists it" =
  zipf ~lang:"de" "Straße" <> None && zipf ~lang:"de" "Fuß" = zipf ~lang:"de" "fuss"

let%prop "normalise changes no plain word and is the full path's answer for every word" =
  Fennec_hunt_prop.forall ~count:500
    QCheck2.Gen.(
      string_size
        ~gen:
          (oneof_list
             [ 'a'; 'z'; 'Q'; '7'; '\''; ' '; '\xc3'; '\x9f'; '\xa4'; '\xe2'; '\x80'; '\x99' ])
        (int_range 0 10))
    (fun w -> normalise w = normalise_changed w)

let%test "curly apostrophes and digits are looked up as wordfreq writes them" =
  zipf ~lang:"en" "don’t" = zipf ~lang:"en" "don't"
  && zipf ~lang:"en" "don't" <> None
  && zipf ~lang:"de" "1979" = zipf ~lang:"de" "0000"
