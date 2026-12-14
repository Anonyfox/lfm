(* The shared copy engine (section 13): Go lfm's internal/slop, with its rules, tells and thresholds.
   Texts are normalised once (lowercase, straight quotes); every pattern runs in one call of the
   regex engine; each rule kind reads the matches as Go's did. It never rewrites input. *)
open Lfm_base

type allow = { rule : string; phrase : string }

type hit = {
  rule : string;
  block : int;
  text : string;  (** The matched text, or for copy.tells the whole message. *)
  phrase : string;  (** copy.tells: the phrase found. *)
  count : int;
}

(* ── Text ── *)

let normalize = Lfm_lang.Split.normalise

(* The code point at byte [i], and the one ending just before it. *)
let cp_at s i = fst (Utf8.decode s i)
let cp_before s i = cp_at s (Utf8.prev s i)
let letter_before s i = i > 0 && Utf8.word (cp_before s i)
let letter_after s i = i < String.length s && Utf8.word (cp_at s i)
let words = Lfm_lang.Split.words

(* Sentence spans in the normalised text. The breaks are found in the original, where case and curly
   quotes still tell them apart; normalising maps code point by code point, so each piece keeps its
   own length and the spans add up. *)
let sentences ~lang original =
  let norm a b = String.length (normalize (String.sub original a (b - a))) in
  let _, _, out =
    List.fold_left
      (fun (pos, npos, acc) (a, b) ->
        let na = npos + norm pos a in
        let nb = na + norm a b in
        (b, nb, (na, nb) :: acc))
      (0, 0, [])
      (Lfm_lang.Split.sentences ~lang original)
  in
  List.rev out

(* A prose sentence ends in . ! or ? after a letter, and is no data row (no middle dot). *)
let prose_sentence s =
  Utf8.length s >= 2
  && (not (Text.contains s "\xc2\xb7"))
  &&
  let n = String.length s in
  (s.[n - 1] = '.' || s.[n - 1] = '!' || s.[n - 1] = '?') && Utf8.word (cp_before s (n - 1))

(* Em dashes used as breaks; one between two numbers is a range (13—14 Nov). *)
let dashes s =
  let n = ref 0 in
  let rec from k =
    match Text.find ~from:k s "\xe2\x80\x94" with
    | None -> ()
    | Some j ->
        let before = String.trim (String.sub s 0 j)
        and after = String.trim (String.sub s (j + 3) (String.length s - j - 3)) in
        let digit c = c >= '0' && c <= '9' in
        if
          not
            (before <> "" && after <> ""
            && digit before.[String.length before - 1]
            && digit after.[0])
        then incr n;
        from (j + 3)
  in
  from 0;
  !n

(* ── Language ── *)

let language explicit text =
  if String.trim explicit <> "" then Lfm_base.Lang_tag.primary explicit
  else
    match Lfm_lang.Detect.language text with
    | Some l -> l
    | None ->
        (* Too little to tell among the eight: German or English by any of their words. *)
        let de = ref 0 and en = ref 0 in
        List.iter
          (fun w ->
            match w with
            | "der" | "die" | "das" | "und" | "ist" | "mit" | "f\xc3\xbcr" | "nicht" | "ein"
            | "eine" ->
                incr de
            | "the" | "and" | "is" | "with" | "for" | "not" | "this" | "your" -> incr en
            | _ -> ())
          (words (normalize text));
        if !de > !en then "de" else if !en > 0 then "en" else "any"

(* ── Patterns ── *)

(* The pattern a rule matches with, from a language's words. *)
let pattern_of_kind (w : Copy_data.words) : Copy_data.kind -> string option = function
  | Phrase p | Sourced p | Unless { pattern = p; _ } | Clauses { pattern = p; _ } -> Some (p w)
  | Dash | Emoji | Duplicate | Rhythm -> None

(* Every pattern of a language, in one list, compiled into one automaton: the rules', their
   exceptions, the tells', the source test. They run folded to ASCII on lowercased text
   (Lfm_lang.Fold), so they are lowercase and case-sensitive. *)
type set = {
  patterns : string list;
  folded : unit -> Lfm_lang.Fold.patterns;  (** Folded when first needed. *)
  at : (string, int) Hashtbl.t;  (** Each rule's place, if it has a pattern. *)
  excepts : (string, int) Hashtbl.t;  (** Each [Unless] rule's exception. *)
  tells : int;  (** Where the tells start. *)
  source : int;
}

let build lang =
  let w = Lfm_lang.Pack.entries ~lang in
  let at = Hashtbl.create 32 and excepts = Hashtbl.create 2 in
  let k = ref 0 and out = ref [] in
  let add p =
    out := p :: !out;
    incr k;
    !k - 1
  in
  List.iter
    (fun (r : Copy_data.rule) ->
      Option.iter (fun p -> Hashtbl.replace at r.id (add p)) (pattern_of_kind w r.kind))
    Copy_data.rules;
  List.iter
    (fun (r : Copy_data.rule) ->
      match r.kind with
      | Unless { except = e; _ } -> Hashtbl.replace excepts r.id (add (e w))
      | _ -> ())
    Copy_data.rules;
  let tells = !k in
  List.iter
    (fun (t : Copy_data.tell) -> ignore (add ({|\b(?:|} ^ t.pattern ^ {|)\b|})))
    Copy_data.tells;
  let source = add (Lfm_lang.Tells.sources lang) in
  let patterns = List.rev !out in
  { patterns; folded = Lfm_lang.Fold.once patterns; at; excepts; tells; source }

(* One set per language with a pack, one for every other language (all packs at once). *)
let key lang = if Lfm_lang.Pack.known lang then Lang_tag.primary lang else ""
let sets = Lfm_lang.Once.table (fun key -> Some (build key))
let set lang = Option.get (sets (key lang))
let patterns ~lang = (set lang).patterns

(* A regex for a literal phrase. *)
let escape s =
  let b = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      if String.contains {|\.+*?()|[]{}^$#&-~|} c then Buffer.add_char b '\\';
      Buffer.add_char b c)
    s;
  Buffer.contents b

(* ── Matching ── *)

(* Allowed spans for a rule: word-bounded occurrences of its allowed phrases. *)
let allowed (allow : allow list) rule text =
  List.concat_map
    (fun (a : allow) ->
      if a.rule <> rule || a.phrase = "" then []
      else
        let p = normalize a.phrase in
        let rec from k acc =
          match Text.find ~from:k text p with
          | None -> List.rev acc
          | Some j ->
              let e = j + String.length p in
              from e
                (if (not (letter_before text j)) && not (letter_after text e) then (j, e) :: acc
                 else acc)
        in
        from 0 [])
    allow

let disabled (allow : allow list) rule =
  List.exists (fun (a : allow) -> a.rule = rule && a.phrase = "") allow

let overlaps spans (a, b) = List.exists (fun (x, y) -> a < y && x < b) spans

(* A match that cuts a word in half is no match: Go's \b knows ASCII letters only. *)
let cuts_word text (a, b) =
  (a > 0 && letter_after text a && letter_before text a)
  || (b < String.length text && letter_before text b && letter_after text b)

(* The hits in normalised texts, from every pattern's matches per text. *)
let hits ~allow ?sentence_blocks ~lang ~(set : set) ~originals texts
    (found : (int * int) list array array) =
  let sentence_blocks =
    match sentence_blocks with Some s -> s | None -> Array.make (Array.length texts) true
  in
  let matches i = found.(i) in
  let source = matches set.source in
  (* Each text's sentences, split once for every rule that reads them. *)
  let sentences_of = Array.map (sentences ~lang) originals in
  let hits = ref [] in
  let add h = hits := h :: !hits in
  (* The rules. *)
  List.iter
    (fun (r : Copy_data.rule) ->
      let applies = match r.kind with Dash -> lang = "de" | _ -> true in
      if applies && not (disabled allow r.id) then begin
        let per = match Hashtbl.find_opt set.at r.id with Some i -> matches i | None -> [||] in
        (* Where an exception starts, in each text: a match starting there is none. *)
        let excepted =
          match Hashtbl.find_opt set.excepts r.id with
          | Some i -> fun t a -> List.exists (fun (x, _) -> x = a) (matches i).(t)
          | None -> fun _ _ -> false
        in
        let lengths = ref [] and seen = Hashtbl.create 16 in
        Array.iteri
          (fun i text ->
            let spans = allowed allow r.id text in
            if text = "" then lengths := []
            else
              match r.kind with
              | Dash ->
                  let n = dashes text in
                  if n > 0 then
                    add
                      {
                        rule = r.id;
                        block = i;
                        text = "em dash in German copy";
                        phrase = "";
                        count = n;
                      }
              | Emoji ->
                  let rec each from =
                    match Utf8.emoji ~from text with
                    | Some (a, l) ->
                        if not (overlaps spans (a, a + l)) then
                          add
                            {
                              rule = r.id;
                              block = i;
                              text = String.sub text a l;
                              phrase = "";
                              count = 1;
                            };
                        each (a + l)
                    | None -> ()
                  in
                  each 0
              | (Duplicate | Rhythm) when sentence_blocks.(i) ->
                  List.iter
                    (fun (a, b) ->
                      let sentence = String.trim (String.sub text a (b - a)) in
                      if overlaps spans (a, b) || not (prose_sentence sentence) then lengths := []
                      else
                        let ws = words sentence in
                        let n = List.length ws in
                        if r.kind = Duplicate then begin
                          let key = String.concat " " ws in
                          if n >= 9 && Hashtbl.mem seen key then
                            add { rule = r.id; block = i; text = sentence; phrase = ""; count = 2 };
                          if n >= 9 then Hashtbl.replace seen key ()
                        end
                        else if n < 4 then lengths := []
                        else begin
                          lengths := n :: !lengths;
                          match !lengths with
                          | a1 :: a2 :: a3 :: a4 :: a5 :: a6 :: _ ->
                              let last = [ a1; a2; a3; a4; a5; a6 ] in
                              if List.fold_left max 0 last - List.fold_left min max_int last <= 1
                              then begin
                                add
                                  {
                                    rule = r.id;
                                    block = i;
                                    text = "six sentences of nearly equal length";
                                    phrase = "";
                                    count = 6;
                                  };
                                lengths := []
                              end
                          | _ -> ()
                        end)
                    sentences_of.(i)
              | Duplicate | Rhythm -> lengths := []
              | Clauses { min; _ } ->
                  List.iter
                    (fun (a, b) ->
                      let inside = List.filter (fun (x, _) -> x >= a && x < b) per.(i) in
                      if List.length inside >= min && not (overlaps spans (a, b)) then
                        add
                          {
                            rule = r.id;
                            block = i;
                            text = String.trim (String.sub text a (b - a));
                            phrase = "";
                            count = min;
                          })
                    sentences_of.(i)
              | Phrase _ | Unless _ | Sourced _ ->
                  if not (match r.kind with Sourced _ -> source.(i) <> [] | _ -> false) then
                    List.iter
                      (fun (a, b) ->
                        if
                          (not (overlaps spans (a, b)))
                          && (not (excepted i a))
                          && not (cuts_word text (a, b))
                        then
                          add
                            {
                              rule = r.id;
                              block = i;
                              text = String.sub text a (b - a);
                              phrase = "";
                              count = 1;
                            })
                      per.(i))
          texts
      end)
    Copy_data.rules;
  (* The tells: stock phrases, and constructions that count from their second use. *)
  if not (disabled allow "copy.tells") then begin
    List.iteri
      (fun k (t : Copy_data.tell) ->
        let per = matches (set.tells + k) in
        let count = ref 0 and first = ref 0 and phrase = ref "" in
        Array.iteri
          (fun i text ->
            if per.(i) <> [] then
              let spans = allowed allow "copy.tells" text in
              List.iter
                (fun (a, b) ->
                  if (not (cuts_word text (a, b))) && not (overlaps spans (a, b)) then begin
                    if !count = 0 then (
                      first := i;
                      phrase := String.sub text a (b - a));
                    incr count
                  end)
                per.(i))
          texts;
        if !count >= t.min then
          let message =
            if t.min > 1 then
              Printf.sprintf "%s and %d more like it: a construction generated copy repeats."
                (Text.quote !phrase) (!count - 1)
            else if !count > 1 then
              Printf.sprintf "%s appears %d times: a stock phrase of generated copy."
                (Text.quote !phrase) !count
            else Printf.sprintf "%s is a stock phrase of generated copy." (Text.quote !phrase)
          in
          add
            {
              rule = "copy.tells";
              block = !first;
              text = message;
              phrase = !phrase;
              count = !count;
            })
      Copy_data.tells;
    let ds = ref 0 and ws = ref 0 and first = ref 0 in
    Array.iteri
      (fun i text ->
        ws := !ws + List.length (Text.words text);
        let n = dashes text in
        if n > 0 then (
          if !ds = 0 then first := i;
          ds := !ds + n))
      texts;
    if lang <> "de" && !ds >= 4 && !ds * 100 > !ws then
      add
        {
          rule = "copy.tells";
          block = !first;
          text =
            Printf.sprintf
              "%d em dashes in %d words of copy: a density that reads as generated text." !ds !ws;
          phrase = "";
          count = !ds;
        }
  end;
  List.rev !hits

let analyze ?(allow = []) ?sentence_blocks ~lang (blocks : string array) =
  let texts = Array.map normalize blocks in
  let set = set lang in
  (* An engine that cannot answer is said, never read as a clean text. *)
  match Lfm_lang.Fold.scan (set.folded ()) (Array.to_list texts) with
  | Error e -> Error e
  | Ok found -> (
      match Array.find_map (function Error e -> Some e | Ok _ -> None) found with
      | Some e -> Error e
      | None ->
          Ok
            (hits ~allow ?sentence_blocks ~lang ~set ~originals:blocks texts
               (Array.map (function Ok per -> per | Error _ -> [||]) found)))

(* ── Project bans: phrases or patterns the config names ── *)

type ban = { phrase : string; regex : string }

let ban_pattern b =
  if b.phrase <> "" then "(?i)" ^ escape (normalize (String.trim b.phrase)) else "(?i)" ^ b.regex

let validate_regex r =
  match Lfm_native.Regex.scan [ r ] [ "" ] with
  | Ok [| Error e |] -> Error e
  | Ok _ -> Ok ()
  | Error e -> Error e

(* Each ban's matches, by block: (ban index, block, matched text). *)
let bans (bs : ban list) (blocks : string array) =
  if bs = [] then Ok []
  else
    let texts = Array.map normalize blocks in
    match Lfm_native.Regex.scan (List.map ban_pattern bs) (Array.to_list texts) with
    | Error e -> Error e
    | Ok found -> (
        match Array.find_map (function Error e -> Some e | Ok _ -> None) found with
        | Some e -> Error e
        | None ->
            Ok
              (List.concat
                 (List.mapi
                    (fun k b ->
                      match found.(k) with
                      | Error _ -> []
                      | Ok per ->
                          List.concat
                            (Array.to_list
                               (Array.mapi
                                  (fun i ms ->
                                    List.filter_map
                                      (fun (a, e) ->
                                        let text = texts.(i) in
                                        (* A phrase matches whole words only. *)
                                        if
                                          b.phrase <> ""
                                          && (letter_before text a || letter_after text e)
                                        then None
                                        else Some (k, i, String.sub text a (e - a)))
                                      ms)
                                  per)))
                    bs)))

(* ── Tests: every rule's own example and quiet text ── *)

let%fixture rules_in lang text =
  match analyze ~lang [| text |] with
  | Ok hs -> List.map (fun h -> h.rule) hs
  | Error e -> failwith e

let%test
    "every rule reports its examples and stays quiet on their quiet texts, in each language they \
     name [budget 150ms: every rule's examples in eight languages]" =
  List.for_all
    (fun (r : Copy_data.rule) ->
      List.for_all
        (fun (lang, example, quiet) ->
          let ok =
            (example = "" || List.mem r.id (rules_in lang example))
            && not (List.mem r.id (rules_in lang quiet))
          in
          if not ok then Printf.eprintf "copy rule off its %s examples: %s\n" lang r.id;
          ok)
        r.examples)
    Copy_data.rules

let%test "a rule that reads the packs has examples beyond English and German" =
  List.for_all
    (fun (r : Copy_data.rule) ->
      match r.kind with
      | (Phrase _ | Unless _ | Sourced _ | Clauses _)
        when not (List.mem r.id [ "copy.internal-leak"; "copy.filler" ]) ->
          List.exists (fun (l, _, _) -> l <> "en" && l <> "de") r.examples
      | _ -> true)
    Copy_data.rules

let%test "a page's language chooses its words; a language without a pack reads them all" =
  rules_in "fr" "Un service de classe mondiale." = [ "copy.hype" ]
  && rules_in "en" "Un service de classe mondiale." = []
  && rules_in "ja" "Un service de classe mondiale." = [ "copy.hype" ]
  && rules_in "any" "World-class service." = [ "copy.hype" ]

let%test "tells: stock phrases, repeated constructions, em-dash density" =
  let tell lang ts =
    List.filter_map
      (fun h -> if h.rule = "copy.tells" then Some h.text else None)
      (match analyze ~lang ts with Ok hs -> hs | Error e -> failwith e)
  in
  List.exists
    (fun m -> Text.contains m "\"unlock your full potential\" is a stock phrase")
    (tell "en" [| "Unlock your full potential today." |])
  && tell "de" [| "Das ist mühelos." |] = []
  && List.exists
       (fun m -> Text.contains m "and 1 more like it")
       (tell "de" [| "Das ist mühelos."; "Und mühelos schnell." |])
  && List.exists
       (fun m -> Text.contains m "em dashes")
       (tell "en"
          [|
            "One \xe2\x80\x94 two \xe2\x80\x94 three \xe2\x80\x94 four \xe2\x80\x94 five words \
             here.";
          |])
  && tell "en" [| "From 13\xe2\x80\x9414 Nov." |] = []
  && tell "en" [| "We unlocked it." |] = []

let%test "allowances, language detection and bans" =
  analyze
    ~allow:[ { rule = "copy.tells"; phrase = "unlock your full potential" } ]
    ~lang:"en"
    [| "Unlock your full potential." |]
  = Ok []
  && language "" "Das ist die Lösung und sie ist gut" = "de"
  && language "de-AT" "" = "de"
  && language "" "x" = "any"
  && bans
       [ { phrase = "best in town"; regex = "" }; { phrase = ""; regex = "\\bcheap\\w*" } ]
       [| "The Best in town!"; "Cheapest deals" |]
     = Ok [ (0, 0, "best in town"); (1, 1, "cheapest") ]
  && Result.is_error (validate_regex "(")

let%test "every built-in pattern folds to ASCII, so names no capital letter, in every language" =
  List.for_all
    (fun l -> Lfm_lang.Fold.refused ((set l).folded ()) = [])
    ("" :: Lfm_lang.Pack.languages)
