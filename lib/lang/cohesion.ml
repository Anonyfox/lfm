type passage = {
  first : int;
  words : int;
  content : int;
  echoes : int;
  step : float option;
  rated : int;
  ratings : (Norms.scale * float) list;
}

type t = {
  sentences : int;
  words : int;
  pairs : int;
  linked : int;
  pronoun_linked : int;
  longest_gap : int;
  restated : int;
  content : int;
  echoes : int;
  similar : float list;
  passages : passage list;
  connectives : (Classes.kind * int) list;
  restating : int;
}

let connective_kinds = Classes.[ Causal; Contrast; Temporal; Additive; Consequence ]

(* A content word's key: its first five letters, so "kapitel" and "kapiteln" meet. Words come
   normalised ({!Freq.normalise}). *)
let key w = if Lfm_base.Utf8.length w > 5 then Lfm_base.Utf8.sub w 0 5 else w

(* Content keys are numbered once per measure, so a sentence's keys are a sorted array of distinct
   numbers and comparing sentences compares numbers. *)
module Ids = Hashtbl.Make (String)

(* How many of [a]'s numbers [b] holds; [stop] ends the count there. *)
let common ?(stop = max_int) (a : int array) (b : int array) =
  let rec go i j c =
    if c >= stop || i >= Array.length a || j >= Array.length b then c
    else
      let x = Array.unsafe_get a i and y = Array.unsafe_get b j in
      if x < y then go (i + 1) j c else if x > y then go i (j + 1) c else go (i + 1) (j + 1) (c + 1)
  in
  go 0 0 0

(* What a word brings to every sentence it is in: its key's number when it is long enough and not a
   number (-1 otherwise), its vector's row (-1 for none) and that row's weight. *)
type word = { kid : int; row : int; weight : float }

let rec holds (recent : int array) (k : int) i =
  i < Array.length recent && (recent.(i) = k || holds recent k (i + 1))

let measure ~lang paragraphs =
  let sentences = ref 0 and words = ref 0 and pairs = ref 0 and linked = ref 0 in
  let pron = ref 0 and gap = ref 0 and longest = ref 0 and restated = ref 0 and restating = ref 0 in
  let conn = Array.make (List.length connective_kinds) 0 in
  let content_n = ref 0 and echoes = ref 0 in
  let similar = ref [] and passages = ref [] in
  (* The passage being read: where it starts, its counts, its summed meaning. *)
  let p_first = ref 0 and p_n = ref 0 and p_content = ref 0 and p_echoes = ref 0 in
  let p_acc = Array.make Vectors.dim 0. in
  (* The plain sum of its content words' vectors, which the ratings read. *)
  let p_plain = Array.make Vectors.dim 0. and p_rated = ref 0 in
  let close_passage () =
    if !p_n > 0 then begin
      let ratings =
        if !p_rated = 0 then []
        else List.map (fun sc -> (sc, Norms.of_sum sc p_plain !p_rated)) Norms.scales
      in
      passages :=
        (!p_first, !p_n, !p_content, !p_echoes, Vectors.unit (Array.copy p_acc), !p_rated, ratings)
        :: !passages;
      Array.fill p_acc 0 Vectors.dim 0.;
      Array.fill p_plain 0 Vectors.dim 0.;
      p_rated := 0;
      p_n := 0;
      p_content := 0;
      p_echoes := 0
    end
  in
  let paragraph = ref (-1) in
  let window = ref [] in
  let s_acc = Array.make Vectors.dim 0. in
  let ids = Ids.create 1024 in
  let id k =
    match Ids.find_opt ids k with
    | Some i -> i
    | None ->
        let i = Ids.length ids in
        Ids.add ids k i;
        i
  in
  (* Each word looked up once per measure. *)
  let seen = Ids.create 1024 in
  let word w =
    match Ids.find_opt seen w with
    | Some x -> x
    | None ->
        let content =
          Lfm_base.Utf8.length w >= 3 && String.exists (fun c -> not (c >= '0' && c <= '9')) w
        in
        let row = match Vectors.index ~lang w with Some i -> i | None -> -1 in
        let x =
          {
            kid = (if content then id (key w) else -1);
            row;
            weight = (if row >= 0 then Vectors.weight ~lang w else 0.);
          }
        in
        Ids.replace seen w x;
        x
  in
  List.iter
    (fun p ->
      incr paragraph;
      let ss = Split.sentence_texts ~lang p in
      let prev = ref None and prev_meaning = ref None in
      (* The keys of the last 25 words of the paragraph so far (-1 for words that carry none). *)
      let recent = Array.make 25 (-1) and r_at = ref 0 in
      List.iter
        (fun s ->
          let ws = Array.of_list (List.map Freq.normalise (Split.words s)) in
          let read = Classes.read ~lang ws in
          incr sentences;
          words := !words + Array.length ws;
          List.iteri
            (fun i k -> conn.(i) <- conn.(i) + List.length (Classes.find read k))
            connective_kinds;
          restating := !restating + List.length (Classes.find read Restate);
          if !p_n = 0 then p_first := !paragraph;
          Array.fill s_acc 0 Vectors.dim 0.;
          let keys = ref [] and has_pronoun = ref false in
          Array.iteri
            (fun at w ->
              let fn = Classes.is read Function at and pr = Classes.is read Pronoun at in
              if pr then has_pronoun := true;
              let x = word w in
              (* A content word: no function word or pronoun, three letters or more, not a number. *)
              let ki = if fn || pr then -1 else x.kid in
              if ki >= 0 then begin
                keys := ki :: !keys;
                incr content_n;
                incr p_content;
                if holds recent ki 0 then (
                  incr echoes;
                  incr p_echoes)
              end;
              recent.(!r_at) <- ki;
              r_at := (!r_at + 1) mod 25;
              if not (fn || pr || x.row < 0) then
                if ki >= 0 then begin
                  Vectors.add2 ~lang s_acc x.weight p_plain 1. x.row;
                  incr p_rated
                end
                else Vectors.add ~lang s_acc x.row x.weight)
            ws;
          let keys = Array.of_list (List.sort_uniq Int.compare !keys) in
          Array.iteri (fun j x -> p_acc.(j) <- p_acc.(j) +. x) s_acc;
          let meaning = Vectors.unit (Array.copy s_acc) in
          (match (!prev_meaning, meaning) with
          | Some a, Some b when Option.is_some !prev -> similar := Vectors.cosine a b :: !similar
          | _ -> ());
          prev_meaning := meaning;
          p_n := !p_n + Array.length ws;
          if !p_n >= 250 then close_passage ();
          (match !prev with
          | None -> ()
          | Some pk ->
              incr pairs;
              if common ~stop:1 pk keys > 0 then (
                incr linked;
                gap := 0)
              else if !has_pronoun then (
                incr pron;
                gap := 0)
              else (
                incr gap;
                longest := max !longest !gap));
          (* Restated: shares half the content of one of the last five sentences. *)
          let n = Array.length keys in
          if n >= 4 then
            if List.exists (fun (k, kn) -> kn >= 4 && 2 * common k keys >= min kn n) !window then
              incr restated;
          window := (keys, n) :: List.filteri (fun i _ -> i < 4) !window;
          prev := Some keys)
        ss;
      gap := 0)
    paragraphs;
  {
    sentences = !sentences;
    words = !words;
    pairs = !pairs;
    linked = !linked;
    pronoun_linked = !pron;
    longest_gap = !longest;
    restated = !restated;
    similar = List.rev !similar;
    passages =
      (close_passage ();
       let rec go prev = function
         | [] -> []
         | (first, words, content, echoes, meaning, rated, ratings) :: rest ->
             let step =
               match (prev, meaning) with
               | Some a, Some b -> Some (1. -. Vectors.cosine a b)
               | _ -> None
             in
             { first; words; content; echoes; step; rated; ratings }
             :: go (match meaning with Some _ -> meaning | None -> prev) rest
       in
       go None (List.rev !passages));
    content = !content_n;
    echoes = !echoes;
    connectives = List.mapi (fun i k -> (k, conn.(i))) connective_kinds;
    restating = !restating;
  }

(* ── Tests ── *)

let%test "linked pairs, a pronoun link, a gap and a restatement" =
  let t =
    measure ~lang:"en"
      [
        "The baker opened the shop at dawn. The shop smelled of bread. She smiled. Rain fell on \
         Tuesday. The baker opened the shop early at dawn.";
      ]
  in
  t.sentences = 5 && t.pairs = 4 && t.linked = 1 && t.pronoun_linked = 1 && t.longest_gap = 2
  && t.restated = 1

let%test "connectives by kind and restating phrases are counted" =
  let t = measure ~lang:"de" [ "Er blieb, weil es regnete. Das heißt, er blieb aber trotzdem." ] in
  List.assoc Classes.Causal t.connectives = 1
  && List.assoc Classes.Contrast t.connectives = 2
  && t.restating = 1
