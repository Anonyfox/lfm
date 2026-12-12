open Lfm_base

let languages = List.sort compare (List.map fst Freq_data.files)
let floor = 3.0

let attribution =
  "word frequencies: wordfreq 3.2.0 by Robyn Speer (with SUBTLEX by Marc Brysbaert et al., freely \
   available), CC BY-SA 4.0 https://creativecommons.org/licenses/by-sa/4.0/, converted to text by \
   lfm"

(* A language's list, parsed on first use: word to centibels. *)
(* A language's list, parsed on first use: word to centibels. *)
let table =
  Once.table (fun lang ->
      Option.map
        (fun data ->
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
                      (String.split_on_char ' '
                         (String.sub line (tab + 1) (String.length line - tab - 1))))
            (String.split_on_char '\n' data);
          words)
        (List.assoc_opt lang Freq_data.files))

let normalise w =
  let w = Utf8.lowercase w in
  let w = Text.replace_all w ~sub:"\xe2\x80\x99" ~by:"'" in
  (* wordfreq case-folds: "straße" is listed as "strasse". *)
  let w = Text.replace_all w ~sub:"\xc3\x9f" ~by:"ss" in
  String.map (fun c -> if c >= '0' && c <= '9' then '0' else c) w

let zipf_normal ~lang w =
  match table lang with
  | None -> None
  | Some t -> Option.map (fun cb -> 9. -. (float_of_int cb /. 100.)) (Hashtbl.find_opt t w)

let zipf ~lang w = zipf_normal ~lang (normalise w)

(* ── Tests ── *)

let%test "the eight languages, common words high, rare words absent" =
  languages = [ "de"; "en"; "es"; "fr"; "it"; "nl"; "pl"; "pt" ]
  && (match zipf ~lang:"de" "Die" with Some z -> z > 7. | None -> false)
  && (match zipf ~lang:"en" "the" with Some z -> z > 7. | None -> false)
  && (match (zipf ~lang:"en" "house", zipf ~lang:"en" "abridged") with
    | Some a, Some b -> a > b && b >= floor
    | _ -> false)
  && zipf ~lang:"en" "qzxwvj" = None
  && zipf ~lang:"xx" "the" = None

let%test "sharp s is looked up case-folded, as wordfreq lists it" =
  zipf ~lang:"de" "Straße" <> None && zipf ~lang:"de" "Fuß" = zipf ~lang:"de" "fuss"

let%test "curly apostrophes and digits are looked up as wordfreq writes them" =
  zipf ~lang:"en" "don’t" = zipf ~lang:"en" "don't"
  && zipf ~lang:"en" "don't" <> None
  && zipf ~lang:"de" "1979" = zipf ~lang:"de" "0000"
