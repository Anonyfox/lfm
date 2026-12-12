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
  steps : float list;
  connectives : (Classes.kind * int) list;
  restating : int;
}

let connective_kinds = Classes.[ Causal; Contrast; Temporal; Additive; Consequence ]

(* A content word's key: its first five letters, lowercased, so "Kapitel" and "Kapiteln" meet. *)
let key w =
  let w = Lfm_base.Utf8.lowercase w in
  if Lfm_base.Utf8.length w > 5 then Lfm_base.Utf8.sub w 0 5 else w

let content ~lang w =
  Lfm_base.Utf8.length w >= 3
  && String.exists (fun c -> not (c >= '0' && c <= '9')) w
  && (not (Classes.mem ~lang Function w))
  && not (Classes.mem ~lang Pronoun w)

module S = Set.Make (String)

let measure ~lang paragraphs =
  let sentences = ref 0 and words = ref 0 and pairs = ref 0 and linked = ref 0 in
  let pron = ref 0 and gap = ref 0 and longest = ref 0 and restated = ref 0 and restating = ref 0 in
  let conn = Hashtbl.create 8 in
  let content_n = ref 0 and echoes = ref 0 in
  let similar = ref [] and passage = ref [] and passage_words = ref 0 and passages = ref [] in
  let close_passage () =
    if !passage <> [] then begin
      Option.iter (fun v -> passages := v :: !passages) (Vectors.mean ~lang (List.rev !passage));
      passage := [];
      passage_words := 0
    end
  in
  let window = ref [] in
  List.iter
    (fun p ->
      let ss = Split.sentence_texts ~lang p in
      let prev = ref None and prev_meaning = ref None in
      (* The last 25 words of the paragraph so far, as keys of the content words among them. *)
      let recent = Queue.create () in
      List.iter
        (fun s ->
          let ws = Array.of_list (Split.words s) in
          incr sentences;
          words := !words + Array.length ws;
          List.iter
            (fun k ->
              let n = List.length (Classes.find ~lang k ws) in
              Hashtbl.replace conn k (n + Option.value (Hashtbl.find_opt conn k) ~default:0))
            connective_kinds;
          restating := !restating + List.length (Classes.find ~lang Restate ws);
          let keys =
            Array.fold_left
              (fun acc w -> if content ~lang w then S.add (key w) acc else acc)
              S.empty ws
          in
          let has_pronoun = Array.exists (Classes.mem ~lang Pronoun) ws in
          let meaning = Vectors.mean ~lang (Array.to_list ws) in
          (match (!prev_meaning, meaning) with
          | Some a, Some b when !prev <> None -> similar := Vectors.cosine a b :: !similar
          | _ -> ());
          prev_meaning := meaning;
          passage := List.rev_append (Array.to_list ws) !passage;
          passage_words := !passage_words + Array.length ws;
          if !passage_words >= 250 then close_passage ();
          Array.iter
            (fun w ->
              let c = content ~lang w in
              let k = if c then Some (key w) else None in
              (match k with
              | Some k ->
                  incr content_n;
                  if Queue.fold (fun found x -> found || x = Some k) false recent then incr echoes
              | None -> ());
              Queue.push k recent;
              if Queue.length recent > 25 then ignore (Queue.pop recent))
            ws;
          (match !prev with
          | None -> ()
          | Some pk ->
              incr pairs;
              if not (S.is_empty (S.inter pk keys)) then (
                incr linked;
                gap := 0)
              else if has_pronoun then (
                incr pron;
                gap := 0)
              else (
                incr gap;
                longest := max !longest !gap));
          (* Restated: shares half the content of one of the last five sentences. *)
          if S.cardinal keys >= 4 then
            if
              List.exists
                (fun k ->
                  S.cardinal k >= 4
                  && 2 * S.cardinal (S.inter k keys) >= min (S.cardinal k) (S.cardinal keys))
                !window
            then incr restated;
          window := keys :: List.filteri (fun i _ -> i < 4) !window;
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
    steps =
      (close_passage ();
       let ps = List.rev !passages in
       let rec go = function
         | a :: (b :: _ as rest) -> (1. -. Vectors.cosine a b) :: go rest
         | _ -> []
       in
       go ps);
    content = !content_n;
    echoes = !echoes;
    connectives =
      List.map (fun k -> (k, Option.value (Hashtbl.find_opt conn k) ~default:0)) connective_kinds;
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
