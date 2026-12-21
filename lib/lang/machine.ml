(* copy.machine (section 13): whether a text shares the measurable habits of generated prose. Each
   paragraph is read once into counts; a window's features are a pure function of its paragraphs'
   counts and the bits the predictability engine gives them, so passages are ranked by recounting,
   never by reading again. *)
open Lfm_base

let min_words = 150
let window_words = 500

type feature =
  (* rhythm *)
  | Sentence_burstiness
  | Paragraph_burstiness
  | Mean_sentence
  | Short_sentences
  | Mid_length_sentences
  | Long_sentences
  | One_sentence_paragraphs
  | Even_paragraphs
  (* punctuation *)
  | Commas
  | Semicolons
  | Parentheses
  | Colons
  | Questions
  | Dashes
  | Asides
  | Punctuation_entropy
  (* vocabulary *)
  | Lexical_diversity
  | Word_length_spread
  | Opener_diversity
  | Repeated_trigrams
  | Top_word_share
  (* language habits *)
  | Participles
  | Nominals
  | Person
  | Fillers
  | Habits
  (* predictability *)
  | Bits
  | Generic_gain
  | Current_gain
  | Human_gain

(* The position in every vector and every model: fixed, as fitted models depend on it. *)
let to_int = function
  | Sentence_burstiness -> 0
  | Paragraph_burstiness -> 1
  | Mean_sentence -> 2
  | Short_sentences -> 3
  | Mid_length_sentences -> 4
  | Long_sentences -> 5
  | One_sentence_paragraphs -> 6
  | Even_paragraphs -> 7
  | Commas -> 8
  | Semicolons -> 9
  | Parentheses -> 10
  | Colons -> 11
  | Questions -> 12
  | Dashes -> 13
  | Asides -> 14
  | Punctuation_entropy -> 15
  | Lexical_diversity -> 16
  | Word_length_spread -> 17
  | Opener_diversity -> 18
  | Repeated_trigrams -> 19
  | Top_word_share -> 20
  | Participles -> 21
  | Nominals -> 22
  | Person -> 23
  | Fillers -> 24
  | Habits -> 25
  | Bits -> 26
  | Generic_gain -> 27
  | Current_gain -> 28
  | Human_gain -> 29

let features =
  [|
    Sentence_burstiness;
    Paragraph_burstiness;
    Mean_sentence;
    Short_sentences;
    Mid_length_sentences;
    Long_sentences;
    One_sentence_paragraphs;
    Even_paragraphs;
    Commas;
    Semicolons;
    Parentheses;
    Colons;
    Questions;
    Dashes;
    Asides;
    Punctuation_entropy;
    Lexical_diversity;
    Word_length_spread;
    Opener_diversity;
    Repeated_trigrams;
    Top_word_share;
    Participles;
    Nominals;
    Person;
    Fillers;
    Habits;
    Bits;
    Generic_gain;
    Current_gain;
    Human_gain;
  |]

(* The names a fitted model records, to refuse one fitted on other features. *)
let name = function
  | Sentence_burstiness -> "sentence-burstiness"
  | Paragraph_burstiness -> "paragraph-burstiness"
  | Mean_sentence -> "mean-sentence"
  | Short_sentences -> "short-sentences"
  | Mid_length_sentences -> "mid-length-sentences"
  | Long_sentences -> "long-sentences"
  | One_sentence_paragraphs -> "one-sentence-paragraphs"
  | Even_paragraphs -> "even-paragraphs"
  | Commas -> "commas"
  | Semicolons -> "semicolons"
  | Parentheses -> "parentheses"
  | Colons -> "colons"
  | Questions -> "questions"
  | Dashes -> "dashes"
  | Asides -> "asides"
  | Punctuation_entropy -> "punctuation-entropy"
  | Lexical_diversity -> "lexical-diversity"
  | Word_length_spread -> "word-length-spread"
  | Opener_diversity -> "opener-diversity"
  | Repeated_trigrams -> "repeated-trigrams"
  | Top_word_share -> "top-word-share"
  | Participles -> "participles"
  | Nominals -> "nominals"
  | Person -> "person"
  | Fillers -> "fillers"
  | Habits -> "habits"
  | Bits -> "bits"
  | Generic_gain -> "generic-gain"
  | Current_gain -> "current-gain"
  | Human_gain -> "human-gain"

let names = Array.map name features

(* Features that need the language: its pack or its reference texts. *)
let language_specific = function
  | Participles | Nominals | Person | Fillers | Habits | Generic_gain | Current_gain | Human_gain ->
      true
  | _ -> false

(* Evidence of a person only when present: formal human prose lacks fillers too. *)
let capped = function Fillers -> true | _ -> false

(* By position, for the per-window loops. *)
let specific_at = Array.map language_specific features
let capped_at = Array.map capped features

(* ── Text: words and sentences ── *)

let words = Split.words
let cp s i = Utf8.code s i
let closer = Split.closer
let ender = Split.ender
let lower = Utf8.lowercase

(* ── Paragraphs, counted once ── *)

(* A language's word lists as sets, built once. Entries ending in an apostrophe are elisions (j', m',
   n') and match as prefixes: "j'ai" is one word. *)
module H = Hashtbl.Make (String)

type lists = {
  code : string;
  pack : Machine_lang.t;
  fillers : unit H.t;
  person : unit H.t;
  negation : unit H.t;
  elisions : (string * [ `Person | `Negation | `Filler ]) list;
}

let lists =
  Once.table (fun lang ->
      Option.map
        (fun (pack : Machine_lang.t) ->
          let set l =
            let t = H.create 64 in
            List.iter (fun w -> H.replace t w ()) l;
            t
          in
          let elided l =
            String.ends_with ~suffix:"'" l || String.ends_with ~suffix:"\xe2\x80\x99" l
          in
          let el kind l = List.filter_map (fun w -> if elided w then Some (w, kind) else None) l in
          {
            code = lang;
            pack;
            fillers = set pack.fillers;
            person = set pack.person;
            negation = set pack.negation;
            elisions = el `Person pack.person @ el `Negation pack.negation @ el `Filler pack.fillers;
          })
        (Machine_lang.find lang))

let member (l : lists) kind table w =
  H.mem table w
  || List.exists
       (fun (p, k) ->
         k = kind && String.length w > String.length p && String.starts_with ~prefix:p w)
       l.elisions

(* Words as integers, shared by every text of one call: windows count with integer keys, which
   only ever compare. Each language keeps a word's id with what its lists say of it, so a word met
   again costs one lookup. *)
type vocabulary = { ids : int H.t; known : (string, int H.t) Hashtbl.t }

let vocabulary () = { ids = H.create 4096; known = Hashtbl.create 8 }

let id (v : vocabulary) w =
  match H.find_opt v.ids w with
  | Some i -> i
  | None ->
      let i = H.length v.ids in
      H.replace v.ids w i;
      i

(* What a language's lists say of a lowercased word, as bits beside its id. *)
let person = 1
let filler = 2
let nominal = 4

let nominal_word (l : lists) t =
  Utf8.length t >= 7
  && String.for_all (fun c -> not (c >= '0' && c <= '9')) t
  && List.exists (fun s -> String.ends_with ~suffix:s t) l.pack.nominal

type para = {
  tokens : int array;  (** Lowercased words, as vocabulary ids. *)
  lengths : int array;  (** Each word's length in characters. *)
  sentence_words : int array;  (** Words per sentence, for sentences that have words. *)
  openers : int array;  (** Each sentence's first word, lowercased, as a vocabulary id. *)
  questions : int;
  commas : int;
  semis : int;
  parens : int;
  colons : int;
  dashes : int;
  exclaims : int;
  habits : int;  (** Habit words and phrases, gap constructions and corrective framing. *)
  participles : int;
  nominals : int;  (** Abstract nouns: words of 7+ letters with one of the pack's suffixes. *)
  persons : int;  (** First- and second-person words. *)
  fillers : int;  (** Hedges, fillers and particles. *)
  bytes : int;  (** With the blank line after it, as the engine reads it. *)
}

let read_para (l : lists option) (v : vocabulary) ~matches p =
  let ws = Array.of_list (words p) in
  let lowered = Array.map lower ws in
  let ss = Split.sentence_texts ?lang:(Option.map (fun l -> l.code) l) p in
  (* Each sentence with words: its first word and how many it has, counted without a list. *)
  let per =
    List.filter_map
      (fun s ->
        let first = ref "" in
        let n =
          Split.fold_words
            (fun n a b ->
              if n = 0 then first := String.sub s a (b - a);
              n + 1)
            0 s
        in
        if n = 0 then None else Some (s, !first, n))
      ss
  in
  (* The five marks counted in one pass. *)
  let commas = ref 0 and semis = ref 0 and parens = ref 0 and colons = ref 0 and exclaims = ref 0 in
  for i = 0 to String.length p - 1 do
    match String.unsafe_get p i with
    | ',' -> incr commas
    | ';' -> incr semis
    | '(' -> incr parens
    | ':' -> incr colons
    | '!' -> incr exclaims
    | _ -> ()
  done;
  let dashes =
    let n = ref 0 and i = ref 0 in
    while !i < String.length p do
      let c = Utf8.code p !i and l = Utf8.size p !i in
      if c = 0x2014 || c = 0x2013 then incr n;
      i := !i + l
    done;
    !n
  in
  let known =
    let code = match l with Some l -> l.code | None -> "" in
    match Hashtbl.find_opt v.known code with
    | Some t -> t
    | None ->
        let t = H.create 1024 in
        Hashtbl.replace v.known code t;
        t
  in
  let entry w =
    match H.find_opt known w with
    | Some e -> e
    | None ->
        let flags =
          match l with
          | None -> 0
          | Some l ->
              (if member l `Person l.person w then person else 0)
              lor (if member l `Filler l.fillers w then filler else 0)
              lor if nominal_word l w then nominal else 0
        in
        let e = (id v w lsl 3) lor flags in
        H.replace known w e;
        e
  in
  let entries = Array.map entry lowered in
  let tally bit = Array.fold_left (fun a e -> if e land bit <> 0 then a + 1 else a) 0 entries in
  let corrections, nominals, persons, fillers =
    match l with
    | None -> (0, 0, 0, 0)
    | Some l ->
        let starts s pre =
          String.starts_with ~prefix:pre s
          && (String.length s = String.length pre
             || pre.[String.length pre - 1] = ' '
             || not (Utf8.word (cp s (String.length pre))))
        in
        let rec go n = function
          | prev :: (cur :: _ as rest) ->
              let hit =
                List.exists (starts cur) l.pack.correction
                &&
                let w = words prev in
                List.length w <= 20
                && List.exists (fun x -> member l `Negation l.negation (lower x)) w
              in
              go (if hit then n + 1 else n) rest
          | _ -> n
        in
        (go 0 ss, tally nominal, tally person, tally filler)
  in
  {
    tokens = Array.map (fun e -> e lsr 3) entries;
    lengths = Array.map Utf8.length ws;
    sentence_words = Array.of_list (List.map (fun (_, _, n) -> n) per);
    openers = Array.of_list (List.map (fun (_, w, _) -> id v (lower w)) per);
    questions =
      List.length
        (List.filter
           (fun (s, _, _) ->
             let rec strip i =
               if i > 0 && closer (cp s (Utf8.prev s i)) then strip (Utf8.prev s i) else i
             in
             let e = strip (String.length s) in
             e > 0 && s.[e - 1] = '?')
           per);
    commas = !commas;
    semis = !semis;
    parens = !parens;
    colons = !colons;
    dashes;
    exclaims = !exclaims;
    habits = fst matches + corrections;
    participles = snd matches;
    nominals;
    persons;
    fillers;
    bytes = String.length p + 2;
  }

(* ── Features of a window ── *)

let mean_cv (v : float array) =
  let n = Array.length v in
  if n = 0 then (0., 0.)
  else
    let mean = Array.fold_left ( +. ) 0. v /. float n in
    if mean = 0. then (0., 0.)
    else
      let sq = Array.fold_left (fun a x -> Float.fma (x -. mean) (x -. mean) a) 0. v in
      (mean, sqrt (sq /. float n) /. mean)

(* Counting integer keys. *)
module Counts = Hashtbl.Make (Int)

(* Counts per word id, in an array as long as the largest id: ids are dense. *)
let tally_ids (tokens : int array) = Array.make (1 + Array.fold_left max (-1) tokens) 0

(* The moving-average type-token ratio over windows of [n] words. *)
let mattr (tokens : int array) n =
  let len = Array.length tokens in
  let n = min n len in
  if n = 0 then 0.
  else
    let counts = tally_ids tokens and distinct = ref 0 in
    let add t =
      let c = counts.(t) in
      if c = 0 then incr distinct;
      counts.(t) <- c + 1
    and drop t =
      let c = counts.(t) in
      if c = 1 then decr distinct;
      counts.(t) <- c - 1
    in
    for i = 0 to n - 1 do
      add tokens.(i)
    done;
    let sum = ref (float !distinct /. float n) and windows = ref 1 in
    for i = n to len - 1 do
      drop tokens.(i - n);
      add tokens.(i);
      sum := !sum +. (float !distinct /. float n);
      incr windows
    done;
    !sum /. float !windows

(* The share of positions whose trigram came before. Three word ids are packed into one key (never
   negative); ids beyond 2^20 (a vocabulary of a million words) share a slot, which only a training
   run of that size could reach. The keys seen are an open-addressing set, at most half full. *)
let repeated_trigrams (t : int array) =
  let n = Array.length t in
  if n < 3 then 0.
  else
    let m = 0xfffff in
    let rec room r = if r >= 2 * n then r else room (2 * r) in
    let slots = Array.make (room 16) (-1) in
    let mask = Array.length slots - 1 in
    (* Whether [k] was there already; it is from now on. *)
    let rec seen k i =
      let s = Array.unsafe_get slots i in
      if s = k then true
      else if s < 0 then (
        Array.unsafe_set slots i k;
        false)
      else seen k ((i + 1) land mask)
    in
    let repeats = ref 0 in
    for i = 0 to n - 3 do
      let k = ((t.(i) land m) lsl 40) lor ((t.(i + 1) land m) lsl 20) lor (t.(i + 2) land m) in
      if seen k (((k * 0x1E3779B97F4A7C15) lsr 20) land mask) then incr repeats
    done;
    float !repeats /. float (n - 2)

(* The share of the words that the [k] most frequent take: summed from a histogram of the counts,
   largest first. *)
let top_share (t : int array) k =
  let counts = tally_ids t in
  Array.iter (fun w -> counts.(w) <- counts.(w) + 1) t;
  let by_count = Array.make (Array.length t + 1) 0 in
  Array.iter (fun c -> if c > 0 then by_count.(c) <- by_count.(c) + 1) counts;
  let top = ref 0 and left = ref k and c = ref (Array.length t) in
  while !left > 0 && !c > 0 do
    let take = min !left by_count.(!c) in
    top := !top + (take * !c);
    left := !left - take;
    decr c
  done;
  float !top /. float (Array.length t)

(* [bits.(m)] for each paragraph: model 0 alone, then the language's references (generic, current,
   human) where it has them. *)
let vector ~known (ps : para array) (bits : float array array) =
  let f = Array.make (Array.length names) 0. in
  let tokens = Array.concat (Array.to_list (Array.map (fun p -> p.tokens) ps)) in
  let n = Array.length tokens in
  let sw = Array.concat (Array.to_list (Array.map (fun p -> p.sentence_words) ps)) in
  let ns = Array.length sw in
  if n = 0 || ns = 0 then (f, n)
  else
    let sum g = Array.fold_left (fun a p -> a + g p) 0 ps in
    let per c = float c /. float ns in
    let set feature v = f.(to_int feature) <- v in
    let lens = Array.map float sw in
    let share pred =
      float (Array.fold_left (fun a x -> if pred x then a + 1 else a) 0 sw) /. float ns
    in
    let np = Array.length ps in
    let pshare pred =
      float
        (Array.fold_left
           (fun a p -> if pred (Array.length p.sentence_words) then a + 1 else a)
           0 ps)
      /. float np
    in
    set Sentence_burstiness (snd (mean_cv lens));
    set Paragraph_burstiness (snd (mean_cv (Array.map (fun p -> float (Array.length p.tokens)) ps)));
    set Mean_sentence (fst (mean_cv lens));
    set Short_sentences (share (fun x -> x < 6));
    set Mid_length_sentences (share (fun x -> x >= 8 && x <= 20));
    set Long_sentences (share (fun x -> x > 30));
    set One_sentence_paragraphs (pshare (fun c -> c = 1));
    set Even_paragraphs (pshare (fun c -> c >= 2 && c <= 4));
    let commas = sum (fun p -> p.commas)
    and semis = sum (fun p -> p.semis)
    and parens = sum (fun p -> p.parens)
    and colons = sum (fun p -> p.colons)
    and questions = sum (fun p -> p.questions)
    and dashes = sum (fun p -> p.dashes)
    and exclaims = sum (fun p -> p.exclaims) in
    set Commas (per commas);
    set Semicolons (per semis);
    set Parentheses (per parens);
    set Colons (per colons);
    set Questions (per questions);
    set Dashes (per dashes);
    set Asides (per (semis + parens + dashes + questions + exclaims));
    (let marks = [ commas; semis; parens; colons; questions; dashes; exclaims; ns ] in
     let total = float (List.fold_left ( + ) 0 marks) in
     set Punctuation_entropy
       (List.fold_left
          (fun a m ->
            if m > 0 then
              let q = float m /. total in
              a -. (q *. Float.log2 q)
            else a)
          0. marks));
    set Lexical_diversity (mattr tokens 100);
    set Word_length_spread
      (snd
         (mean_cv
            (Array.map float (Array.concat (Array.to_list (Array.map (fun p -> p.lengths) ps))))));
    (let openers = Counts.create 64 in
     Array.iter (fun p -> Array.iter (fun o -> Counts.replace openers o 0) p.openers) ps;
     set Opener_diversity (float (Counts.length openers) /. float ns));
    set Repeated_trigrams (repeated_trigrams tokens);
    set Top_word_share (top_share tokens 10);
    if known then begin
      set Participles (per (sum (fun p -> p.participles)));
      set Nominals (float (sum (fun p -> p.nominals)) /. float n);
      set Person (float (sum (fun p -> p.persons)) *. 1000. /. float n);
      set Fillers (float (sum (fun p -> p.fillers)) *. 1000. /. float n);
      set Habits (float (sum (fun p -> p.habits)) *. 1000. /. float n)
    end;
    (* Bits per byte alone, and the bits per byte each reference saves. *)
    let bytes = float (sum (fun p -> p.bytes)) in
    let total m = Array.fold_left ( +. ) 0. bits.(m) /. bytes in
    if Array.length bits > 0 then begin
      let alone = total 0 in
      set Bits alone;
      List.iteri
        (fun k name -> if Array.length bits > k + 1 then set name (alone -. total (k + 1)))
        [ Generic_gain; Current_gain; Human_gain ]
    end;
    (f, n)

(* ── Windows ── *)

let lang_of language = match Lfm_base.Lang_tag.primary language with "" -> "en" | base -> base

(* Paragraphs grouped into runs of about [window_words]; a short rest joins the last run. Indices
   into the paragraphs. *)
let windows (counts : int array) =
  let out = ref [] and cur = ref [] and n = ref 0 in
  Array.iteri
    (fun i c ->
      cur := i :: !cur;
      n := !n + c;
      if !n >= window_words then begin
        out := List.rev !cur :: !out;
        cur := [];
        n := 0
      end)
    counts;
  (match (!cur, !out) with
  | [], _ -> ()
  | rest, last :: before when !n < min_words -> out := (last @ List.rev rest) :: before
  | rest, _ -> out := List.rev rest :: !out);
  List.rev !out

type window = {
  lang : string;
  paras : para array;
  index : int array;  (** Each paragraph's index among the text's paragraphs. *)
  first : int;  (** Its first paragraph's index in the text. *)
  bits : float array array;  (** [model][paragraph of the window]. *)
}

let prose_words = 10

(* Running prose: a block of [prose_words] words or more that holds a sentence. Headings, labels,
   buttons and short list items are not what the estimate reads, in the corpus or on a page. *)
let prose p =
  List.length (words p) >= prose_words
  &&
  let n = String.length p in
  let rec any i =
    i < n
    &&
    let c = Utf8.code p i and l = Utf8.size p i in
    ender c || any (i + l)
  in
  any 0

(* Every text's paragraphs counted and windowed, and every window's bits, in one engine call each
   for patterns and predictability. *)
let prepare texts =
  let texts =
    List.map
      (fun (language, paragraphs) ->
        ( lang_of language,
          List.filter (fun (_, p) -> prose p) (List.mapi (fun i p -> (i, String.trim p)) paragraphs)
        ))
      texts
  in
  (* Pattern counts, one scan per language that has prose: none is compiled for nothing. *)
  let by_lang = Hashtbl.create 8 in
  List.iter
    (fun (lang, ps) ->
      let ps = List.map snd ps in
      if ps <> [] && Machine_lang.find lang <> None then
        Hashtbl.replace by_lang lang (ps @ Option.value ~default:[] (Hashtbl.find_opt by_lang lang)))
    texts;
  let counts = Hashtbl.create 256 in
  Hashtbl.iter
    (fun lang ps ->
      let l = Option.get (Machine_lang.find lang) in
      let ps = List.sort_uniq compare ps in
      (* Folded to ASCII, lowercase, as the patterns are. Only counts are taken. *)
      match Fold.scan (Fold.patterns [ l.habits; l.gaps; l.participle ]) ps with
      | Ok [| Ok h; Ok g; Ok p |] ->
          List.iteri
            (fun k para ->
              Hashtbl.replace counts (lang, para)
                (List.length h.(k) + List.length g.(k), List.length p.(k)))
            ps
      | _ -> failwith ("copy.machine: the " ^ lang ^ " patterns do not compile"))
    by_lang;
  let vocabulary = vocabulary () in
  let read lang p =
    read_para (lists lang) vocabulary
      ~matches:(Option.value ~default:(0, 0) (Hashtbl.find_opt counts (lang, p)))
      p
  in
  let texts =
    List.map
      (fun (lang, ps) ->
        let paras = Array.of_list (List.map (fun (_, p) -> read lang p) ps) in
        let strs = Array.of_list (List.map snd ps) in
        let orig = Array.of_list (List.map fst ps) in
        let counts = Array.map (fun p -> Array.length p.tokens) paras in
        (* Too little prose for an estimate: no windows, so no engine call and no reference tables. *)
        let ws = if Array.fold_left ( + ) 0 counts < min_words then [] else windows counts in
        (lang, paras, strs, ws, orig))
      texts
  in
  let requests =
    List.concat_map
      (fun (lang, _, strs, ws, _) ->
        List.map
          (fun idx ->
            { Lfm_native.Predict.paragraphs = List.map (fun i -> strs.(i)) idx; lang = Some lang })
          ws)
      texts
  in
  match Lfm_native.Predict.measure requests with
  | Error e -> Error e
  | Ok bits ->
      let bits = ref bits in
      Ok
        (List.map
           (fun (lang, paras, _, ws, orig) ->
             List.map
               (fun idx ->
                 let b = List.hd !bits in
                 bits := List.tl !bits;
                 {
                   lang;
                   paras = Array.of_list (List.map (fun i -> paras.(i)) idx);
                   index = Array.of_list (List.map (fun i -> orig.(i)) idx);
                   first = orig.(List.hd idx);
                   bits = b;
                 })
               ws)
           texts)

let window_features (w : window) = vector ~known:(Machine_lang.find w.lang <> None) w.paras w.bits

(* The window without paragraph [k]: recounted, its bits less that paragraph's. Later paragraphs keep
   the bits they cost with [k] read before them, an approximation that slightly undervalues a
   paragraph that later ones repeat; reading the window again per paragraph would cost an engine
   call each. *)
let without (w : window) k =
  let drop a = Array.of_list (List.filteri (fun i _ -> i <> k) (Array.to_list a)) in
  { w with paras = drop w.paras; index = drop w.index; bits = Array.map drop w.bits }

let measure texts =
  Result.map
    (List.map
       (List.map (fun w ->
            let f, n = window_features w in
            (w.lang, f, n))))
    (prepare texts)

(* ── Scoring ── *)

type signal = { feature : feature; detail : string; weight : float }

type estimate = {
  words : int;
  score : float;  (** 0 to 1: how strongly the text matches generated prose. *)
  likely : bool;
  signals : signal list;
  strongest : int;  (** The first paragraph of the window that matches most. *)
  logits : float array;
  scored : bool;
}

let unscored words =
  { words; score = 0.; likely = false; signals = []; strongest = 0; logits = [||]; scored = false }

let describe feature v human =
  let more = v > human in
  let pick a b = if more then a else b in
  match feature with
  | Sentence_burstiness ->
      Printf.sprintf "sentence lengths vary %s than in human writing (%.2f; human around %.2f)"
        (pick "more" "less") v human
  | Paragraph_burstiness ->
      Printf.sprintf "paragraph lengths vary %s than usual (%.2f; human around %.2f)"
        (pick "more" "less") v human
  | Mean_sentence -> Printf.sprintf "sentences average %.0f words (human around %.0f)" v human
  | Short_sentences ->
      Printf.sprintf "%.0f%% of sentences under six words (human around %.0f%%)" (v *. 100.)
        (human *. 100.)
  | Mid_length_sentences ->
      Printf.sprintf "%.0f%% of sentences run 8 to 20 words (human around %.0f%%)" (v *. 100.)
        (human *. 100.)
  | Long_sentences ->
      Printf.sprintf "%.0f%% of sentences over thirty words (human around %.0f%%)" (v *. 100.)
        (human *. 100.)
  | One_sentence_paragraphs ->
      Printf.sprintf "%.0f%% one-sentence paragraphs (human around %.0f%%)" (v *. 100.)
        (human *. 100.)
  | Even_paragraphs ->
      Printf.sprintf "%.0f%% of paragraphs have two to four sentences (human around %.0f%%)"
        (v *. 100.) (human *. 100.)
  | Commas -> Printf.sprintf "%.1f commas per sentence (human around %.1f)" v human
  | Semicolons -> pick "more semicolons than people use" "fewer semicolons than people use"
  | Parentheses ->
      pick "more parentheses and asides than people use"
        "fewer parentheses and asides than people use"
  | Colons ->
      Printf.sprintf "%.2f colons per sentence (human around %.2f)%s" v human
        (pick ": set-ups before a reveal" "")
  | Questions -> Printf.sprintf "%.2f questions per sentence (human around %.2f)" v human
  | Dashes -> Printf.sprintf "%.2f dashes per sentence (human around %.2f)" v human
  | Asides ->
      Printf.sprintf "%.2f asides, doubts or exclamations per sentence (human around %.2f)" v human
  | Punctuation_entropy -> pick "punctuation is unusually varied" "punctuation keeps to a few marks"
  | Lexical_diversity ->
      Printf.sprintf "word choice is %s varied than in human writing (%.2f; human around %.2f)"
        (pick "more" "less") v human
  | Word_length_spread ->
      pick "word lengths are more mixed than usual" "word lengths are unusually even"
  | Opener_diversity ->
      pick "sentence openings vary more than in human writing"
        "sentences open with the same few words"
  | Repeated_trigrams ->
      pick "the same three-word phrases return"
        "no phrase ever returns, where people repeat themselves"
  | Top_word_share ->
      pick "a few words carry much of the text"
        "the most common words carry less of the text than usual"
  | Participles ->
      Printf.sprintf "%.2f participle clauses after a comma per sentence (human around %.2f)" v
        human
  | Nominals ->
      Printf.sprintf "%.1f%% abstract nouns (human around %.1f%%)" (v *. 100.) (human *. 100.)
  | Person ->
      Printf.sprintf "%.0f first- and second-person words per 1000 (human around %.0f)" v human
  | Fillers -> Printf.sprintf "%.0f hedges and fillers per 1000 words (human around %.0f)" v human
  | Habits ->
      pick
        "habits of current models: corrective framing (\"It isn't X. It's Y.\"), signposting, pet \
         words"
        "fewer of the habits of current models than people show"
  | Bits ->
      pick "the text is less predictable than human prose"
        "the text is as predictable as repetitive prose"
  | Generic_gain ->
      pick "its phrasing is predictable from stock generated copy"
        "its phrasing is less predictable from stock generated copy than people's is"
  | Current_gain ->
      pick "its phrasing is predictable from what current models write"
        "its phrasing is less predictable from what current models write than people's is"
  | Human_gain ->
      pick "its phrasing is predictable from human prose"
        "its phrasing is less predictable from human prose than people's is"

(* A window's standardized features and, per profile, each feature's contribution and the log-odds:
   the one computation the rule runs and the training tool calibrates. *)
let contributions (m : Machine_model.t) lang f =
  let known, st, profiles =
    match List.assoc_opt lang m.langs with
    | Some st -> (true, st, m.full)
    | None -> (false, List.assoc "other" m.langs, m.agnostic)
  in
  let z =
    Array.mapi
      (fun i v ->
        if (not known) && specific_at.(i) then 0.
        else
          let z = (v -. st.mean.(i)) /. st.scale.(i) in
          if capped_at.(i) && z < 0. then 0. else z)
      f
  in
  ( st,
    Array.mapi
      (fun k (p : Machine_model.profile) ->
        let p = match (known, st.refine.(k)) with true, Some r -> r | _ -> p in
        let contrib = Array.mapi (fun i z -> p.weights.(i) *. z) z in
        (contrib, Array.fold_left ( +. ) p.bias contrib))
      profiles )

let logits m ~lang f = Array.map snd (snd (contributions m lang f))
let sigmoid x = 1. /. (1. +. exp (-.x))

(* A window: per profile, how far its log-odds exceed the threshold; the profile that exceeds most
   decides, gives the signals, and its margin through a sigmoid is the score (0.5 at the threshold,
   so "likely" and "score above 0.5" are the same statement). *)
let score (m : Machine_model.t) (w : window) =
  let f, n = window_features w in
  if n < min_words || m.features <> names then unscored n
  else
    let st, per = contributions m w.lang f in
    let logits = Array.map snd per in
    let best = ref 0 in
    Array.iteri
      (fun k (_, l) ->
        if l -. st.threshold.(k) > logits.(!best) -. st.threshold.(!best) then best := k)
      per;
    let margin = logits.(!best) -. st.threshold.(!best) in
    let ranked =
      List.sort
        (fun (_, a) (_, b) -> compare b a)
        (List.mapi (fun i c -> (i, c)) (Array.to_list (fst per.(!best))))
    in
    let rec take k = function
      | (i, c) :: rest when k < 3 && c >= 0.4 ->
          { feature = features.(i); detail = describe features.(i) f.(i) st.human.(i); weight = c }
          :: take (k + 1) rest
      | _ -> []
    in
    {
      words = n;
      score = sigmoid margin;
      likely = margin > 0.;
      signals = take 0 ranked;
      strongest = w.first;
      logits;
      scored = true;
    }

(* A text of several windows: the mean of its windows' log-odds per profile against the document
   threshold (the window threshold where too few documents calibrate one). The signals and the
   strongest paragraph come from the window that scores highest. *)
let combine (m : Machine_model.t) lang (es : estimate list) =
  match List.filter (fun e -> e.scored) es with
  | [] -> unscored (List.fold_left (fun a e -> a + e.words) 0 es)
  | [ e ] -> { e with words = List.fold_left (fun a e -> a + e.words) 0 es }
  | scored ->
      let st =
        match List.assoc_opt lang m.langs with Some st -> st | None -> List.assoc "other" m.langs
      in
      let thresholds = Option.value ~default:st.threshold st.document in
      let n = float (List.length scored) in
      let margin =
        Array.fold_left Float.max neg_infinity
          (Array.mapi
             (fun k t -> (List.fold_left (fun a e -> a +. e.logits.(k)) 0. scored /. n) -. t)
             thresholds)
      in
      let top =
        List.fold_left (fun b e -> if e.score > b.score then e else b) (List.hd scored) scored
      in
      {
        top with
        words = List.fold_left (fun a e -> a + e.words) 0 es;
        score = sigmoid margin;
        likely = margin > 0.;
      }

type passage = { paragraph : int; contribution : float }
type analysis = { estimate : estimate; passages : passage list }

(* Each text's estimate and, when it is likely, the [limit] paragraphs whose removal lowers their
   window's score most. Silent ([scored = false]) until a model is fitted. *)
let analyze ?(model = Machine_model.fitted) ?(limit = 3) texts =
  match model with
  | None -> Ok (List.map (fun _ -> { estimate = unscored 0; passages = [] }) texts)
  | Some m ->
      Result.map
        (List.map2
           (fun (language, _) ws ->
             let es = List.map (score m) ws in
             let estimate = combine m (lang_of language) es in
             let passages =
               if not estimate.likely then []
               else
                 List.concat
                   (List.map2
                      (fun w (e : estimate) ->
                        if not e.scored then []
                        else
                          List.filter_map
                            (fun k ->
                              let r = score m (without w k) in
                              if r.scored then
                                Some { paragraph = w.index.(k); contribution = e.score -. r.score }
                              else None)
                            (List.init (Array.length w.paras) Fun.id))
                      ws es)
                 |> List.stable_sort (fun a b -> compare b.contribution a.contribution)
                 |> List.filteri (fun i _ -> i < limit)
             in
             { estimate; passages })
           texts)
        (prepare texts)

(* ── Tests ── *)

(* The window features as hash tables counted them: the oracles of the test below. *)
let%fixture mattr_before (tokens : int array) n =
  let len = Array.length tokens in
  let n = min n len in
  if n = 0 then 0.
  else
    let counts = Counts.create 256 and distinct = ref 0 in
    let get t = Option.value ~default:0 (Counts.find_opt counts t) in
    let add t =
      let c = get t in
      if c = 0 then incr distinct;
      Counts.replace counts t (c + 1)
    and drop t =
      let c = get t in
      if c = 1 then decr distinct;
      Counts.replace counts t (c - 1)
    in
    for i = 0 to n - 1 do
      add tokens.(i)
    done;
    let sum = ref (float !distinct /. float n) and windows = ref 1 in
    for i = n to len - 1 do
      drop tokens.(i - n);
      add tokens.(i);
      sum := !sum +. (float !distinct /. float n);
      incr windows
    done;
    !sum /. float !windows

(* Three word ids packed into one key; ids beyond 2^20 (a vocabulary of a million words) share a
   slot, which only a training run of that size could reach. *)
let%fixture repeated_trigrams_before (t : int array) =
  let n = Array.length t in
  if n < 3 then 0.
  else
    let seen = Counts.create n and repeats = ref 0 and m = 0xfffff in
    for i = 0 to n - 3 do
      let k = ((t.(i) land m) lsl 40) lor ((t.(i + 1) land m) lsl 20) lor (t.(i + 2) land m) in
      if Counts.mem seen k then incr repeats else Counts.replace seen k 0
    done;
    float !repeats /. float (n - 2)

let%fixture top_share_before (t : int array) k =
  let counts = Counts.create 256 in
  Array.iter
    (fun w -> Counts.replace counts w (1 + Option.value ~default:0 (Counts.find_opt counts w)))
    t;
  let v = List.sort (fun a b -> compare b a) (Counts.fold (fun _ c l -> c :: l) counts []) in
  let rec take i acc = function x :: r when i < k -> take (i + 1) (acc + x) r | _ -> acc in
  float (take 0 0 v) /. float (Array.length t)

let%prop "the window features count as the hash tables did" =
  Fennec_hunt_prop.forall ~count:500
    QCheck2.Gen.(pair (array_size (int_range 0 300) (int_range 0 40)) (int_range 1 60))
    (fun (t, n) ->
      Float.equal (mattr t n) (mattr_before t n)
      && Float.equal (repeated_trigrams t) (repeated_trigrams_before t)
      && Float.equal (top_share t (n mod 12)) (top_share_before t (n mod 12)))

let%test "every feature has its own position and name, in the order of the names" =
  Array.length features = 30
  && Array.for_all Fun.id (Array.mapi (fun i f -> to_int f = i) features)
  && List.length (List.sort_uniq compare (Array.to_list names)) = 30
  && names.(0) = "sentence-burstiness"
  && names.(29) = "human-gain"
  && List.length (List.filter language_specific (Array.to_list features)) = 8

let%test "windows of about 500 words; a short rest joins the last" =
  windows [| 300; 300; 300; 300 |] = [ [ 0; 1 ]; [ 2; 3 ] ]
  && windows [| 300; 300; 100 |] = [ [ 0; 1; 2 ] ]
  && windows [| 100 |] = [ [ 0 ] ]
  && windows [||] = []

let%fixture text n =
  List.init n (fun i ->
      Printf.sprintf
        "We tested the oven on day %d and it ran hot again. The bread came out dark, so we lowered \
         it by ten degrees. Nobody liked the crust. Next time we will try the stone instead, and \
         maybe a longer proof (if the dough lets us)."
        i)

let%test "features are finite; the language's habits and references count" =
  match
    measure
      [
        ("en", text 12);
        ( "de",
          List.init 14 (fun _ ->
              "Ein kurzer Text über Brot, den wir für diesen Test geschrieben haben.") );
        ("xx", text 4);
      ]
  with
  | Ok [ [ ("en", f, _) ]; [ ("de", g, _) ]; [ ("xx", h, _) ] ] ->
      Array.for_all Float.is_finite f
      && f.(to_int Bits) > 0.
      && f.(to_int Generic_gain) <> 0.
      && f.(to_int Person) > 0.
      && f.(to_int Fillers) > 0.
      && g.(to_int Mean_sentence) = 12.
      && h.(to_int Person) = 0.
      && h.(to_int Generic_gain) = 0.
  | _ -> false

let%test "too little prose for an estimate: no window, no engine call" =
  match measure [ ("en", text 2); ("en", []) ] with Ok [ []; [] ] -> true | _ -> false

let%test "habits: phrases, gaps and corrective framing" =
  (* The paragraph after enough neutral prose for a window. *)
  let habits p =
    match prepare [ ("en", text 4 @ [ p ]) ] with Ok [ [ w ] ] -> w.paras.(4).habits | _ -> -1
  in
  habits "Let's dive in. We leverage seamless tools. We bake bread every morning in the old shop."
  = 3
  && habits "This is not a course. It's a kit for bakers who work alone at night." = 1
  && habits "A plain sentence about the bread we bake every morning in the shop." = 0

let%test "only running prose is read; passages keep the text's paragraph numbers" =
  match
    prepare [ ("en", ("Our bakery" :: "Opening hours" :: text 4) @ [ "Contact us"; "Buy now" ]) ]
  with
  | Ok [ [ w ] ] -> w.index = [| 2; 3; 4; 5 |] && w.first = 2
  | _ -> false

let%fixture toy () =
  let n = Array.length names in
  let one = Array.make n 1. and zero = Array.make n 0. in
  let w = Array.init n (fun i -> if features.(i) = Habits then 2. else 0.) in
  let base =
    {
      Machine_model.mean = zero;
      scale = one;
      human = zero;
      threshold = [| 2.2; 2.2 |];
      document = None;
      refine = [| None; None |];
    }
  in
  {
    Machine_model.features = names;
    full = [| { weights = w; bias = -3. }; { weights = zero; bias = -9. } |];
    agnostic = [| { weights = zero; bias = -9. }; { weights = zero; bias = -9. } |];
    langs = [ ("en", base); ("other", base) ];
  }

let%test "scoring, signals and the passages that carry them" =
  let clean = text 8 in
  let marked =
    List.mapi
      (fun i p ->
        if i = 5 then p ^ " Let's dive in: we leverage seamless, robust and pivotal tools." else p)
      clean
  in
  match
    analyze ~model:(Some (toy ())) [ ("en", clean); ("en", marked); ("en", [ "Too short." ]) ]
  with
  | Ok [ a; b; c ] ->
      (not a.estimate.likely) && b.estimate.likely
      && List.map (fun s -> s.feature) b.estimate.signals = [ Habits ]
      && (match b.passages with p :: _ -> p.paragraph = 5 && p.contribution > 0. | [] -> false)
      && not c.estimate.scored
  | _ -> false

let%test "silent without a fitted model" =
  match analyze ~model:None [ ("en", text 8) ] with Ok [ a ] -> not a.estimate.scored | _ -> false

let%test "questions behind closing quotes; German quotes end sentences; French elisions count" =
  let p = read_para (lists "fr") (vocabulary ()) ~matches:(0, 0) in
  (p "Il a demandé : « Vraiment ? » Puis il est parti, et j'ai attendu sans rien dire du tout.")
    .questions = 1
  && (p "Il a demandé : « Vraiment ? » Puis il est parti, et j'ai attendu sans rien dire du tout.")
       .persons = 1
  && (read_para (lists "en") (vocabulary ()) ~matches:(0, 0)
        "She asked, \"Is it ready?\u{201D} Nobody knew.")
       .questions = 1
