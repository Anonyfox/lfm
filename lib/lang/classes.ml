type kind = Function | Pronoun | Causal | Contrast | Temporal | Additive | Consequence | Restate

let kinds = [ Function; Pronoun; Causal; Contrast; Temporal; Additive; Consequence; Restate ]

let name = function
  | Function -> "function"
  | Pronoun -> "pronoun"
  | Causal -> "causal"
  | Contrast -> "contrast"
  | Temporal -> "temporal"
  | Additive -> "additive"
  | Consequence -> "consequence"
  | Restate -> "restate"

let of_name n = List.find_opt (fun k -> name k = n) kinds
let%fixture languages () = List.sort compare (List.map fst Classes_data.files)
let lower = Freq.normalise

type entries = {
  words : (string, unit) Hashtbl.t;  (** One-word entries. *)
  phrases : (string, string array list) Hashtbl.t;  (** By first word, longest first. *)
  elisions : string list;  (** Prefixes ending in an apostrophe. *)
}

let empty () = { words = Hashtbl.create 256; phrases = Hashtbl.create 64; elisions = [] }

(* A language's classes, parsed on first use: each section's lines joined, its entries split at
   commas. *)
let parse data =
  let t = Hashtbl.create 8 in
  let add k item =
    let e = match Hashtbl.find_opt t k with Some e -> e | None -> empty () in
    let item = lower (String.trim item) in
    let e =
      if item = "" then e
      else if String.ends_with ~suffix:"'" item && not (String.contains item ' ') then
        { e with elisions = item :: e.elisions }
      else
        match Array.of_list (List.map lower (Split.words item)) with
        | [||] -> e
        | [| w |] ->
            Hashtbl.replace e.words w ();
            e
        | ws ->
            let others = Option.value (Hashtbl.find_opt e.phrases ws.(0)) ~default:[] in
            Hashtbl.replace e.phrases ws.(0)
              (List.sort (fun a b -> compare (Array.length b) (Array.length a)) (ws :: others));
            e
    in
    Hashtbl.replace t k e
  in
  let flush k buf = List.iter (add k) (String.split_on_char ',' (Buffer.contents buf)) in
  let current = ref None and buf = Buffer.create 4096 in
  List.iter
    (fun raw ->
      let line = String.trim raw in
      if line = "" || line.[0] = '#' then ()
      else if line.[0] = '[' && line.[String.length line - 1] = ']' then begin
        Option.iter (fun k -> flush k buf) !current;
        Buffer.clear buf;
        current := of_name (String.sub line 1 (String.length line - 2))
      end
      else begin
        Buffer.add_char buf ' ';
        Buffer.add_string buf line
      end)
    (String.split_on_char '\n' data);
  Option.iter (fun k -> flush k buf) !current;
  t

let index = function
  | Function -> 0
  | Pronoun -> 1
  | Causal -> 2
  | Contrast -> 3
  | Temporal -> 4
  | Additive -> 5
  | Consequence -> 6
  | Restate -> 7

module H = Hashtbl.Make (String)

(* What a word is in every class at once, so a sentence's words are looked up once each: the classes
   it is a one-word entry of (bit [index k]), per class the phrases it starts, longest first, and
   the classes it starts one of. *)
type info = { mask : int; starts : string array list array; opens : int }

let nothing = { mask = 0; starts = Array.make 8 []; opens = 0 }

type lexicon = { infos : info H.t; elided : string list array  (** Per class. *) }

let lexicon parsed =
  let infos = H.create 1024 and elided = Array.make 8 [] in
  let info w = match H.find_opt infos w with Some i -> i | None -> nothing in
  Hashtbl.iter
    (fun k (e : entries) ->
      let i = index k in
      elided.(i) <- e.elisions;
      Hashtbl.iter
        (fun w () ->
          let n = info w in
          H.replace infos w { n with mask = n.mask lor (1 lsl i) })
        e.words;
      Hashtbl.iter
        (fun w ps ->
          let n = info w in
          let starts = Array.copy n.starts in
          starts.(i) <- ps;
          let opens = if ps = [] then n.opens land lnot (1 lsl i) else n.opens lor (1 lsl i) in
          H.replace infos w { n with starts; opens })
        e.phrases)
    parsed;
  { infos; elided }

let table =
  Once.table (fun lang ->
      Option.map (fun d -> lexicon (parse d)) (List.assoc_opt lang Classes_data.files))

(* [present]: the classes some word is an entry of or starts a phrase of. *)
type words = { ws : string array; at : info array; lex : lexicon option; present : int }

let read ~lang ws =
  match table lang with
  | None -> { ws; at = [||]; lex = None; present = 0 }
  | Some l ->
      let at = Array.map (fun w -> Option.value (H.find_opt l.infos w) ~default:nothing) ws in
      let present = Array.fold_left (fun m i -> m lor i.mask lor i.opens) 0 at in
      { ws; at; lex = Some l; present }

let is w k i =
  match w.lex with
  | None -> false
  | Some l -> (
      let c = index k in
      w.at.(i).mask land (1 lsl c) <> 0
      ||
      (* Most classes elide nothing: no search, and no closure made for one, per word. *)
      match l.elided.(c) with
      | [] -> false
      | prefixes ->
          let word = w.ws.(i) in
          List.exists (fun p -> String.starts_with ~prefix:p word) prefixes)

let find w k =
  match w.lex with
  | None -> []
  | Some l ->
      let c = index k in
      let bit = 1 lsl c and elides = match l.elided.(c) with [] -> false | _ -> true in
      (* Most sentences hold no entry of a class (nothing to walk), and most words of one that does
         neither are an entry nor start a phrase of it (nothing to look at). *)
      if (not elides) && w.present land bit = 0 then []
      else
        let ws = w.ws in
        let n = Array.length ws in
        let matches_at i p =
          let m = Array.length p in
          i + m <= n
          &&
          let rec go j = j >= m || (String.equal ws.(i + j) p.(j) && go (j + 1)) in
          go 0
        in
        let rec go i acc =
          if i >= n then List.rev acc
          else if
            (not elides)
            && (Array.unsafe_get w.at i).mask lor (Array.unsafe_get w.at i).opens land bit = 0
          then go (i + 1) acc
          else
            match
              (* Most words start no phrase of the class. *)
              match w.at.(i).starts.(c) with
              | [] -> None
              | ps -> List.find_opt (matches_at i) ps
            with
            | Some p -> go (i + Array.length p) ((i, i + Array.length p) :: acc)
            | None -> if is w k i then go (i + 1) ((i, i + 1) :: acc) else go (i + 1) acc
        in
        go 0 []

let mem_normal ~lang k w = is (read ~lang [| w |]) k 0
let mem ~lang k w = mem_normal ~lang k (lower w)
let find_normal ~lang k ws = find (read ~lang ws) k
let%fixture found ~lang k words = find_normal ~lang k (Array.map lower words)

(* ── Tests ── *)

let%fixture words s = Array.of_list (Split.words s)

let%test "every language file parses into all eight classes" =
  List.for_all
    (fun lang ->
      let t = parse (List.assoc lang Classes_data.files) in
      List.for_all
        (fun k ->
          match Hashtbl.find_opt t k with
          | Some e -> Hashtbl.length e.words + Hashtbl.length e.phrases > 0
          | None -> false)
        kinds)
    (languages ())

let%prop "a sentence with no entry of a class finds none, as walking every word finds" =
  (* Sentences of each language's own entries, phrase words and fillers; [present] set to every class
     makes find walk every word. *)
  let gen =
    QCheck2.Gen.(
      pair
        (oneof_list (languages ()))
        (list_size (int_range 0 14)
           (oneof_list
              [
                "because";
                "for";
                "this";
                "reason";
                "weil";
                "aus";
                "diesem";
                "grund";
                "however";
                "then";
                "and";
                "so";
                "in";
                "other";
                "words";
                "the";
                "l'homme";
                "d'abord";
                "donc";
                "pero";
                "porque";
                "dus";
                "maar";
                "więc";
                "quindi";
                "portanto";
                "house";
                "x";
              ])))
  in
  Fennec_hunt_prop.forall ~count:400 gen (fun (lang, ws) ->
      let w = read ~lang (Array.of_list ws) in
      List.for_all (fun k -> find w k = find { w with present = -1 } k) kinds)

let%test "phrases before words, longest first, whole words only" =
  found ~lang:"en" Restate (words "In other words, that is the point. That is to say: no.")
  = [ (0, 3); (3, 5); (7, 11) ]
  && found ~lang:"de" Causal (words "Er blieb, weil es regnete; aus diesem Grund kam sie.")
     = [ (2, 3); (5, 8) ]
  && found ~lang:"en" Causal (words "Becausewise nothing.") = []

let%test "a phrase wrapped onto the next line stays one phrase" =
  found ~lang:"en" Causal (words "We left, and for this reason nobody came.") = [ (3, 6) ]
  && found ~lang:"de" Restate (words "Im Grunde war es gut.") = [ (0, 2) ]

let%test "membership ignores case and curly apostrophes" =
  mem ~lang:"en" Function "The" && mem ~lang:"en" Function "don’t"
  && (not (mem ~lang:"en" Function "house"))
  && not (mem ~lang:"xx" Function "the")
