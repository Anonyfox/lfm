open Lfm_base
module S = Lfm_lang.Split

(* The last [n] words of a text, from a paragraph's start. *)
let tail_words n source =
  let paras = Lfm_lang.Prose.paragraphs source in
  let rec take acc count = function
    | [] -> acc
    | p :: rest ->
        let c = S.word_count p in
        if count + c > n && acc <> [] then acc else take (p :: acc) (count + c) rest
  in
  String.concat "\n\n" (take [] 0 (List.rev paras))

(* Phrases of five words used three times or more in the written chapters: what to avoid next. *)
let worn texts =
  let counts = Hashtbl.create 1024 in
  List.iter
    (fun t ->
      let ws = Array.of_list (List.map Lfm_lang.Freq.normalise (S.words t)) in
      for i = 0 to Array.length ws - 5 do
        let g = String.concat " " (Array.to_list (Array.sub ws i 5)) in
        Hashtbl.replace counts g (1 + Option.value (Hashtbl.find_opt counts g) ~default:0)
      done)
    texts;
  Hashtbl.fold (fun g n acc -> if n >= 3 then (g, n) :: acc else acc) counts []
  |> List.sort (fun (a, x) (b, y) -> compare (y, a) (x, b))
  |> List.filteri (fun i _ -> i < 10)

let first_sentence ~lang source =
  match
    List.filter
      (fun (b : Lfm_lang.Prose.block) -> S.word_count b.text >= 4)
      (Lfm_lang.Prose.of_markdown source)
  with
  | b :: _ -> ( match S.sentence_texts ~lang b.text with s :: _ -> s | [] -> b.text)
  | [] -> ""

(* How many of the latest ledger rows a cast member may miss before the packet names them as absent
   (rewrite/book.md §6: "anyone absent for a long time"). Five: the packet already looks back five
   chapters for repeated openings, and a person gone that long has left a reader's working memory of
   the book; a shorter book names nobody, since five chapters there are most of it. *)
let absent_after = 5

(* Whether a ledger row mentions a name: any of its words, in any column. *)
let mentions name (l : Ledger.row) =
  let low =
    Utf8.lowercase (String.concat " " ([ l.summary; l.changed; l.time ] @ l.opened @ l.closed))
  in
  List.exists
    (fun w -> String.length w >= 2 && Text.contains low (Utf8.lowercase w))
    (Lfm_lang.Split.words name)

(* Cast members no ledger row has mentioned in the last {!absent_after} chapters, with the last
   chapter that did (None: none yet). The narrator is "I" and never named, so never absent. *)
let absent ~narrator cast (rows : Ledger.row list) =
  let k = List.length rows in
  if k < absent_after then []
  else
    let recent = List.filteri (fun i _ -> i >= k - absent_after) rows in
    List.filter_map
      (fun (n, _) ->
        if Some n = narrator || List.exists (mentions n) recent then None
        else
          Some
            ( n,
              List.fold_left
                (fun last (l : Ledger.row) -> if mentions n l then Some l.n else last)
                None rows ))
      cast

let%test "absent: cast no ledger row names in the last five chapters, with where they were last" =
  let row n summary =
    { Ledger.n; summary; changed = ""; opened = []; closed = []; time = ""; line = n }
  in
  let rows =
    List.init 6 (fun i -> row (i + 1) (if i = 0 then "Marie und Thomas ziehen ein." else "Marie."))
  in
  let cast = [ ("Marie", "x"); ("Thomas Berg", "y"); ("Ana", "z"); ("Ich", "w") ] in
  absent ~narrator:(Some "Ich") cast rows = [ ("Thomas Berg", Some 1); ("Ana", None) ]
  && absent ~narrator:None cast (List.filteri (fun i _ -> i < 4) rows) = []
