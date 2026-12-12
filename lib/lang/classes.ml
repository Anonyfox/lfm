open Lfm_base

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
let languages = List.sort compare (List.map fst Classes_data.files)
let lower w = Text.replace_all (Utf8.lowercase w) ~sub:"\xe2\x80\x99" ~by:"'"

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

let table =
  let cache = Hashtbl.create 8 and lock = Mutex.create () in
  fun lang ->
    Mutex.protect lock @@ fun () ->
    match Hashtbl.find_opt cache lang with
    | Some t -> t
    | None ->
        let t = Option.map parse (List.assoc_opt lang Classes_data.files) in
        Hashtbl.replace cache lang t;
        t

let entries ~lang k = Option.bind (table lang) (fun t -> Hashtbl.find_opt t k)

let mem ~lang k w =
  match entries ~lang k with
  | None -> false
  | Some e ->
      let w = lower w in
      Hashtbl.mem e.words w || List.exists (fun p -> String.starts_with ~prefix:p w) e.elisions

let find ~lang k words =
  match entries ~lang k with
  | None -> []
  | Some e ->
      let ws = Array.map lower words in
      let n = Array.length ws in
      let matches_at i p =
        let m = Array.length p in
        i + m <= n
        &&
        let rec go j = j >= m || (ws.(i + j) = p.(j) && go (j + 1)) in
        go 0
      in
      let rec go i acc =
        if i >= n then List.rev acc
        else
          let phrase =
            match Hashtbl.find_opt e.phrases ws.(i) with
            | Some ps -> List.find_opt (matches_at i) ps
            | None -> None
          in
          match phrase with
          | Some p -> go (i + Array.length p) ((i, i + Array.length p) :: acc)
          | None ->
              if
                Hashtbl.mem e.words ws.(i)
                || List.exists (fun p -> String.starts_with ~prefix:p ws.(i)) e.elisions
              then go (i + 1) ((i, i + 1) :: acc)
              else go (i + 1) acc
      in
      go 0 []

(* ── Tests ── *)

let%fixture words s = Array.of_list (Split.words s)

let%test "every language file parses into all eight classes" =
  List.for_all
    (fun lang ->
      List.for_all
        (fun k ->
          match entries ~lang k with
          | Some e -> Hashtbl.length e.words + Hashtbl.length e.phrases > 0
          | None -> false)
        kinds)
    languages

let%test "phrases before words, longest first, whole words only" =
  find ~lang:"en" Restate (words "In other words, that is the point. That is to say: no.")
  = [ (0, 3); (3, 5); (7, 11) ]
  && find ~lang:"de" Causal (words "Er blieb, weil es regnete; aus diesem Grund kam sie.")
     = [ (2, 3); (5, 8) ]
  && find ~lang:"en" Causal (words "Becausewise nothing.") = []

let%test "a phrase wrapped onto the next line stays one phrase" =
  find ~lang:"en" Causal (words "We left, and for this reason nobody came.") = [ (3, 6) ]
  && find ~lang:"de" Restate (words "Im Grunde war es gut.") = [ (0, 2) ]

let%test "membership ignores case and curly apostrophes" =
  mem ~lang:"en" Function "The" && mem ~lang:"en" Function "don’t"
  && (not (mem ~lang:"en" Function "house"))
  && not (mem ~lang:"xx" Function "the")
