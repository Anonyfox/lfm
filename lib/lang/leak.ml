open Lfm_base
module S = Split
module P = Prose

(* What a buyer never reads (rewrite/book.md §5.2), in a book, a listing, a workbook or a printable:
   AI, unless AI is the product's subject; how it was made; hedges and liability boilerplate; that
   its people are invented; text left from drafting. Each leaked into the trial products on its
   own, so each is an error wherever a reader or a buyer meets the text. *)

type kind = Ai | Made | Hedge | Invented | Draft
type hit = { line : int; kind : kind; sentence : string }

type tag =
  | T_ai  (** names AI *)
  | T_hedge  (** a hedge on its own *)
  | T_self  (** the book naming itself: "this book" *)
  | T_self_hedge  (** a hedge once the book names itself: "this book does not replace" *)
  | T_invented  (** says something is invented *)
  | T_people  (** what a fiction notice calls invented: characters, names, events *)
  | T_verb  (** past participles of making: written, generated *)
  | T_draft  (** text left from drafting *)

(* The phrases live in data/leak/<tag>.txt: lowercase, word by word; a word ending in * matches
   every word it starts, and needs three letters before the *. All eight book languages at once: a
   phrase of one language does not turn up in another's prose. *)
let entries name =
  match List.assoc_opt name Leak_data.files with
  | None -> invalid_arg ("Leak: no data/leak/" ^ name ^ ".txt")
  | Some text ->
      List.filter_map
        (fun l ->
          let l = String.trim l in
          if l = "" || l.[0] = '#' then None else Some l)
        (String.split_on_char '\n' text)

(* Hedges live in the language packs ([hedges]), plain words where a word may end in \p{L}*: here
   that word is a prefix, as a * is in data/leak. *)
let hedges () =
  List.map
    (fun h ->
      String.split_on_char ' ' h
      |> List.map (fun w ->
          let p = {|\p{L}*|} in
          if String.ends_with ~suffix:p w then
            String.sub w 0 (String.length w - String.length p) ^ "*"
          else w)
      |> String.concat " ")
    (Pack.entries ~lang:"" "hedges")

let phrases () =
  [
    (T_ai, entries "ai");
    (T_hedge, hedges ());
    (T_self, entries "self");
    (T_self_hedge, entries "self_hedge");
    (T_invented, entries "invented");
    (T_people, entries "people");
    (T_verb, entries "verb");
    (T_draft, entries "draft" @ Placeholder.phrases ~names:false);
  ]

(* Acronyms name AI only in capitals: "ai" is Italian for "to the", "si" Spanish for "if". *)
let acronyms lang =
  let base = Lfm_base.Lang_tag.primary lang in
  [ "AI"; "A.I."; "LLM"; "LLMs" ]
  @
  match base with
  | "de" -> [ "KI"; "K.I." ]
  | "fr" | "es" | "it" | "pt" -> [ "IA"; "I.A." ]
  | "pl" -> [ "SI" ]
  | _ -> []

(* ── Matching ── *)

type pat = { words : (string * bool) array; tag : tag }
(** Each word, and whether it matches as a prefix. *)

let bit = function
  | T_ai -> 1
  | T_hedge -> 2
  | T_self -> 4
  | T_self_hedge -> 8
  | T_invented -> 16
  | T_people -> 32
  | T_verb -> 64
  | T_draft -> 128

let stem w = if String.ends_with ~suffix:"*" w then String.sub w 0 (String.length w - 1) else w

(* A word's first three bytes and its length class, as one int: the table's key. A prefix pattern
   keeps three letters before its *, so its key is a whole word's too. *)
let key_of s off len =
  let k = min len 3 in
  let v = ref k in
  for j = 0 to k - 1 do
    v := !v lor (Char.code s.[off + j] lsl (8 * (j + 1)))
  done;
  !v

(* The phrases by their first word's key, in an open table of lists: one multiply and one array
   read per word of the book, the common case being an empty bucket. *)
let buckets = 4096
let slot k = ((k * 0x9E3779B1) lsr 16) land (buckets - 1)

type data = {
  table : (int * pat) list array;
  tools : string list;  (** Words that count as tools once the book says how it was made. *)
  fictional : string list;  (** A nonfiction book is about the real world: these are about it. *)
}

(* Parsed on first use, once for every domain. *)
let data =
  let load _ =
    let t = Array.make buckets [] in
    List.iter
      (fun (tag, ps) ->
        List.iter
          (fun p ->
            let words =
              String.split_on_char ' ' p
              |> List.filter (( <> ) "")
              |> List.map (fun w -> (stem w, String.ends_with ~suffix:"*" w))
              |> Array.of_list
            in
            let w0, _ = words.(0) in
            let k = key_of w0 0 (String.length w0) in
            t.(slot k) <- (k, { words; tag }) :: t.(slot k))
          ps)
      (phrases ());
    Some { table = t; tools = entries "tools"; fictional = entries "fictional" }
  in
  let once = Once.table load in
  fun () -> Option.get (once "")

type tokens = { starts : int array; stops : int array; lines : int array; count : int }
(** The words of a normalised text ({!Lfm_lang.Split.fold_words}) and the line each is on. *)

let tokens low =
  let cap = (String.length low / 2) + 1 in
  let starts = Array.make cap 0 and stops = Array.make cap 0 and lines = Array.make cap 0 in
  let line = ref 1 and seen = ref 0 in
  let count =
    S.fold_words
      (fun k a b ->
        for j = !seen to a - 1 do
          if String.unsafe_get low j = '\n' then incr line
        done;
        seen := b;
        starts.(k) <- a;
        stops.(k) <- b;
        lines.(k) <- !line;
        k + 1)
      0 low
  in
  { starts; stops; lines; count }

(* Calls [f i tag] for each phrase that starts at word [i]; [skip tag] passes over phrases whose
   tag is already known. *)
let each_match ?(skip = fun _ -> false) low t f =
  let table = (data ()).table in
  for i = 0 to t.count - 1 do
    let s = t.starts.(i) and e = t.stops.(i) in
    let k = key_of low s (e - s) in
    match table.(slot k) with
    | [] -> ()
    | ps ->
        List.iter
          (fun (pk, p) ->
            let n = Array.length p.words in
            if pk = k && i + n <= t.count && not (skip p.tag) then begin
              let ok = ref true and j = ref 0 in
              while !ok && !j < n do
                let w, prefix = p.words.(!j) in
                let s = t.starts.(i + !j) and e = t.stops.(i + !j) in
                let len = String.length w in
                ok := (if prefix then e - s >= len else e - s = len) && Text.at low s w;
                incr j
              done;
              if !ok then f i p.tag
            end)
          ps
  done

let tags_of low toks =
  let found = ref 0 in
  each_match ~skip:(fun t -> !found land bit t <> 0) low toks (fun _ t -> found := !found lor bit t);
  !found

(* Calls [f i] for each word that starts with one of [stems]. *)
let each_stem low t stems f =
  for i = 0 to t.count - 1 do
    let s = t.starts.(i) and e = t.stops.(i) in
    if List.exists (fun st -> e - s >= String.length st && Text.at low s st) stems then f i
  done

let has_stem low toks stems =
  let found = ref false in
  each_stem low toks stems (fun _ -> found := true);
  !found

let analyse text =
  let low = S.normalise text in
  let toks = tokens low in
  (low, toks, tags_of low toks)

(* Calls [f line] for each acronym of the language in [s], standing as a word of its own. *)
let each_acronym lang s f =
  let acs = acronyms lang and n = String.length s in
  let line = ref 1 in
  let edge i = i = 0 || not (Utf8.word_at s (Utf8.prev s i)) in
  for i = 0 to n - 1 do
    match String.unsafe_get s i with
    | '\n' -> incr line
    | 'A' | 'K' | 'I' | 'S' | 'L' ->
        if
          edge i
          && List.exists
               (fun ac ->
                 let e = i + String.length ac in
                 Text.at s i ac && (e >= n || not (Utf8.word_at s e)))
               acs
        then f !line
    | _ -> ()
  done

let has_acronym lang s =
  let found = ref false in
  each_acronym lang s (fun _ -> found := true);
  !found

(* The lines where something might leak, from one pass over the whole source: what [judge] reads
   closely. Markdown is not stripped here, so this finds a superset; the close reading decides. *)
let candidates ~lang ~fiction source =
  let low = S.normalise source in
  let toks = tokens low in
  let lines = Hashtbl.create 8 in
  let mark l = Hashtbl.replace lines l () in
  let triggers = bit T_ai lor bit T_hedge lor bit T_self lor bit T_invented lor bit T_draft in
  each_match low toks (fun i t -> if bit t land triggers <> 0 then mark toks.lines.(i));
  if not fiction then each_stem low toks (data ()).fictional (fun i -> mark toks.lines.(i));
  each_acronym lang source mark;
  if Placeholder.marked low then
    List.iteri
      (fun i l -> if Placeholder.marked (S.normalise l) then mark (i + 1))
      (String.split_on_char '\n' source);
  lines

(* One sentence's verdict, most specific first. *)
let judge ~lang ~fiction ~ai_ok ~hedges ~narration sentence =
  let low, toks, tags = analyse sentence in
  let has t = tags land bit t <> 0 in
  (* Disclaimers are the book speaking: in fiction only its narration, never a character. *)
  let ntags =
    if narration == sentence then tags
    else
      let _, _, t = analyse narration in
      t
  in
  let nhas t = ntags land bit t <> 0 in
  let ai = has T_ai || has_acronym lang sentence in
  let made = has T_self && has T_verb in
  let d = data () in
  if ai && made then Some Made
  else if ai && not ai_ok then Some Ai
  else if made && List.exists (Text.contains low) d.tools then Some Made
  else if hedges && (nhas T_hedge || (nhas T_self && nhas T_self_hedge)) then Some Hedge
  else if hedges && nhas T_invented && ((not fiction) || nhas T_people) then Some Invented
  else if hedges && (not fiction) && has_stem low toks d.fictional then Some Invented
  else if has T_draft || Placeholder.marked low then Some Draft
  else None

(* The text with every quoted span blanked byte for byte: what the narrator says, not the cast.
   Each quote mark opens or closes, whatever its shape; a paragraph that opens a quote and never
   closes it is speech to its end. *)
let narration text =
  let b = Bytes.of_string text and n = String.length text in
  let inside = ref false in
  let i = ref 0 in
  while !i < n do
    let c, w = Utf8.decode text !i in
    if Utf8.quote_mark c then (
      inside := not !inside;
      Bytes.fill b !i w ' ')
    else if !inside then Bytes.fill b !i w ' ';
    i := !i + w
  done;
  Bytes.to_string b

let count_lines s a b =
  let k = ref 0 in
  for j = a to b - 1 do
    if String.unsafe_get s j = '\n' then incr k
  done;
  !k

let scan ~lang ~fiction ~ai ~hedges source =
  let lines = candidates ~lang ~fiction source in
  if Hashtbl.length lines = 0 then []
  else
    List.concat_map
      (fun (block : P.block) ->
        let raw = block.text in
        let last = block.line + count_lines raw 0 (String.length raw) in
        let rec marked l = l <= last && (Hashtbl.mem lines l || marked (l + 1)) in
        if not (marked block.line) then []
        else
          (* Sentences run across the block's line breaks. *)
          let text = String.map (fun c -> if c = '\n' then ' ' else c) raw in
          let narr = if fiction then narration text else text in
          List.filter_map
            (fun (a, b) ->
              let s = String.sub text a (b - a) in
              let narration = if fiction then String.sub narr a (b - a) else s in
              Option.map
                (fun kind ->
                  {
                    line = block.line + count_lines raw 0 a;
                    kind;
                    sentence = Utf8.clip 138 (String.trim s);
                  })
                (judge ~lang ~fiction ~ai_ok:ai ~hedges ~narration s))
            (S.sentences ~lang text))
      (P.read source)

(* The text names AI: a term or tool, or the language's acronym in capitals. *)
let names_ai ~lang text =
  let _, _, tags = analyse text in
  tags land bit T_ai <> 0 || has_acronym lang text

let message = function
  | Ai -> "names AI"
  | Made -> "says how it was made"
  | Hedge -> "hedges"
  | Invented -> "says its people are invented"
  | Draft -> "carries text left from drafting"

(* ── Tests ── *)

let%fixture kinds ?(lang = "en") ?(fiction = false) ?(ai = false) ?(hedges = true) s =
  List.map (fun h -> h.kind) (scan ~lang ~fiction ~ai ~hedges s)

let%test "AI is named only when it is the subject; how the book was made never" =
  kinds ~lang:"de" ~fiction:true "Sie fragte die KI nach dem Wetter, und die KI log." = [ Ai ]
  && kinds ~lang:"de" ~fiction:true ~ai:true "Sie fragte die KI nach dem Wetter." = []
  && kinds ~lang:"de" ~fiction:true ~ai:true
       "Der gesamte literarische Text dieser Novelle wurde mit künstlicher Intelligenz generiert."
     = [ Made ]
  && kinds ~ai:true "AI generated the text of this guide." = [ Made ]
  && kinds "This guide was written with digital tools." = [ Made ]
  && kinds "Use ChatGPT to draft the letter." = [ Ai ]
  && kinds ~lang:"it" ~fiction:true "Andò ai giardini con gli amici." = []
  && kinds ~lang:"fr" "Ce livre a été rédigé avec l'aide de l'IA." = [ Made ]
  && kinds ~lang:"pl" "Ten tekst powstał przy użyciu sztucznej inteligencji." = [ Ai ]
  && kinds ~lang:"de" ~fiction:true "Er hatte den Brief selbst geschrieben." = []

let%test "hedges, invented people and drafting text, in any of the book languages" =
  kinds "This is general education for US renters, not legal advice." = [ Hedge ]
  && kinds "This book cannot replace a lawyer who knows your city." = [ Hedge ]
  && kinds ~lang:"de" "Dieser Ratgeber ersetzt keine Rechtsberatung." = [ Hedge ]
  && kinds ~lang:"es" "Consulte a un profesional antes de firmar." = [ Hedge ]
  && kinds ~lang:"nl" "Gebruik op eigen risico." = [ Hedge ]
  && kinds "Jo and Mel are fictional." = [ Invented ]
  && kinds "Here's the full fictional statement Jo received." = [ Invented ]
  && kinds ~lang:"de" ~fiction:true "Personen, Orte und Ereignisse sind frei erfunden."
     = [ Invented ]
  && kinds ~lang:"de" ~fiction:true ~hedges:false "Personen und Orte sind frei erfunden." = []
  && kinds ~fiction:true "\"It was pure coincidence,\" she said." = []
  && kinds ~fiction:true "\"I'm not a doctor. Use it at your own risk,\" he said." = []
  && kinds ~fiction:true "Use it at your own risk." = [ Hedge ]
  && kinds ~lang:"de" ~fiction:true "\u{bb}Die KI hat recht\u{ab}, sagte sie." = [ Ai ]
  && kinds ~lang:"de" ~fiction:true "Es gab keine Gew\u{e4}hr gegen das Ungl\u{fc}ck." = []
  && kinds "I hope this helps with your move." = [ Draft ]
  && kinds "Call [insert number] before noon." = [ Draft ]
  && kinds "Ask the landlord for the deposit in writing, and keep the receipt." = []

let%test "Markdown is read as a reader sees it: emphasis, links, quotes, captions and notes" =
  let md =
    "# Eins\n\n\
     This is *not* legal\n\
     advice.\n\n\
     > Written by AI.\n\n\
     ![A chart made with Midjourney](../images/c.png)\n\n\
     ```\n\
     AI in code\n\
     ```\n\n\
     <!-- AI note -->\n\n\
     [^1]: See [the law](https://ai.example.com/AI).\n"
  in
  List.map (fun h -> (h.line, h.kind)) (scan ~lang:"en" ~fiction:false ~ai:false ~hedges:true md)
  = [ (3, Hedge); (6, Ai); (8, Ai) ]

let%test "an acronym stands between dashes and quotes too; a stand-in is a whole bracketed word" =
  kinds "The answer\xe2\x80\x94AI\xe2\x80\x94was wrong." = [ Ai ]
  && kinds "\xe2\x80\x9eAI\xe2\x80\x9c is a word." = [ Ai ]
  && kinds "Sign here: [your name]." = [ Draft ]
  && kinds "The MAIL arrived at the AIRPORT." = []
  && kinds "See [additional notes] below." = []

let%test
    "every language pack's hedge is plain words, and is told by its examples and not by the text \
     it must not match" =
  let plain h =
    String.for_all
      (fun c -> (c >= 'a' && c <= 'z') || c = ' ' || c = '\'' || c = '-' || Char.code c >= 0x80)
      (Text.replace_all h ~sub:{|\p{L}*|} ~by:"")
  in
  List.for_all
    (fun lang ->
      List.for_all
        (fun (e : Pack.example) ->
          let told s = List.mem Hedge (kinds ~lang s) in
          let ok =
            plain e.entry && List.for_all told e.matches && not (List.exists told e.misses)
          in
          if not ok then Printf.eprintf "leak: pack %s hedge %S off its examples\n" lang e.entry;
          ok)
        (Pack.examples lang "hedges"))
    Pack.languages

let%test "every * pattern keeps three letters before the *" =
  List.for_all
    (fun (_, ps) ->
      List.for_all
        (fun p ->
          List.for_all
            (fun w -> (not (String.ends_with ~suffix:"*" w)) || String.length (stem w) >= 3)
            (String.split_on_char ' ' p))
        ps)
    (phrases ())

let%prop
    "never raises on Markdown-like input in any language, and every line is in the text [budget \
     300ms: 500 generated texts]" =
  let pieces =
    [
      "AI";
      "KI";
      "ai";
      "This book";
      " was written ";
      "not legal advice";
      "\"";
      "\xe2\x80\x9c";
      "\xe2\x80\x9e";
      "\xc2\xbb";
      "\xc2\xab";
      "\xe2\x80";
      "\xc3";
      "*";
      "_";
      "[";
      "](";
      ")";
      "[^1]";
      "[^1]: ";
      "![x";
      "<p>";
      "<!--";
      "-->";
      "```";
      "http://x";
      "\n";
      "\n\n";
      ". ";
      "? ";
      "sztuczn";
      "ej inteligencji";
      "Personen sind frei erfunden";
      "[insert";
      " ";
      "'";
    ]
  in
  let gen =
    QCheck2.Gen.(
      map (String.concat "")
        (list_size (int_range 0 80) (oneof [ oneof_list pieces; string_small ])))
  in
  Fennec_hunt_prop.forall ~count:500 gen (fun s ->
      let lines = List.length (String.split_on_char '\n' s) in
      List.for_all
        (fun lang ->
          List.for_all
            (fun (h : hit) -> h.line >= 1 && h.line <= lines)
            (scan ~lang ~fiction:true ~ai:false ~hedges:true s
            @ scan ~lang ~fiction:false ~ai:true ~hedges:false s))
        [ "en"; "de"; "pl" ])
