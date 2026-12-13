(* The vocabulary lives in data/tells/<lang>.txt, in sections; see en.txt for what each holds. *)

type t = {
  habits : string list;
  marked : string list;
  stock : string list;
  tells : string list;
  repeated : string list;
  unsourced : string list;
  sources : string list;
}

let parse text =
  let empty =
    {
      habits = [];
      marked = [];
      stock = [];
      tells = [];
      repeated = [];
      unsourced = [];
      sources = [];
    }
  in
  let t, _ =
    List.fold_left
      (fun (t, section) line ->
        let l = String.trim line in
        if l = "" || l.[0] = '#' then (t, section)
        else if l.[0] = '[' then (t, String.sub l 1 (String.length l - 2))
        else
          let marked, l =
            match Lfm_base.Text.drop_prefix ~prefix:"! " l with
            | Some e -> (true, e)
            | None -> (false, l)
          in
          ( (match section with
            | "habits" ->
                {
                  t with
                  habits = l :: t.habits;
                  marked = (if marked then l :: t.marked else t.marked);
                }
            | "stock" -> { t with stock = l :: t.stock }
            | "tells" -> { t with tells = l :: t.tells }
            | "repeated" -> { t with repeated = l :: t.repeated }
            | "unsourced" -> { t with unsourced = l :: t.unsourced }
            | "sources" -> { t with sources = l :: t.sources }
            | s -> invalid_arg ("Tells: no section [" ^ s ^ "]")),
            section ))
      (empty, "") (String.split_on_char '\n' text)
  in
  {
    habits = List.rev t.habits;
    marked = List.rev t.marked;
    stock = List.rev t.stock;
    tells = List.rev t.tells;
    repeated = List.rev t.repeated;
    unsourced = List.rev t.unsourced;
    sources = List.rev t.sources;
  }

let all = List.map (fun (lang, text) -> (lang, parse text)) Tells_data.files
let languages = List.map fst all
let find tag = List.assoc_opt (Lfm_base.Lang_tag.primary tag) all
let union f = List.concat_map (fun (_, t) -> f t) all

(* The boundaries take no characters, so neighbouring matches all count. *)
let words alternatives = {|\b{start-half}(?:|} ^ String.concat "|" alternatives ^ {|)\b{end-half}|}
let anywhere = [ {|https?://|}; {|\[[0-9]+\]|} ]

let sources tag =
  let own = match find tag with Some t -> t.sources | None -> union (fun t -> t.sources) in
  String.concat "|" (own @ anywhere)

type kind = Stock | Marked | Repeated | Unsourced
type hit = { text : int; kind : kind; phrase : string; count : int }

(* Each language's patterns, folded once: stock, marked, unsourced, sources, then each repeated
   construction on its own, since each counts its own uses. *)
let folded =
  Once.table (fun lang ->
      Option.map
        (fun t ->
          (* a\bz matches nothing: a section a language does not have. *)
          let p l = if l = [] then {|a\bz|} else words l in
          Fold.patterns
            ([ p (t.stock @ t.tells); p t.marked; p t.unsourced; sources lang ]
            @ List.map (fun r -> words [ r ]) t.repeated))
        (find lang))

let matches ~lang texts =
  match folded (Lfm_base.Lang_tag.primary lang) with
  | None -> None
  | Some ps -> (
      match Fold.scan ps texts with
      | Ok r ->
          Some
            (Array.map
               (function
                 | Ok per -> per | Error e -> failwith ("Tells: a pattern does not compile: " ^ e))
               r)
      | Error e -> failwith ("Tells: the patterns do not compile: " ^ e))

let scan ?(kinds = [ Stock; Marked; Repeated; Unsourced ]) ~lang texts =
  match matches ~lang texts with
  | None -> []
  | Some r ->
      let texts = Array.of_list texts in
      let seen = Hashtbl.create 16 in
      let out = ref [] in
      let phrase i (a, b) = String.sub texts.(i) a (b - a) in
      (* A marked word inside a stock phrase already told is not told again. *)
      let told = Array.make (Array.length texts) [] in
      let first kind k =
        Array.iteri
          (fun i spans ->
            List.iter
              (fun ((a, b) as span) ->
                if not (List.exists (fun (x, y) -> a < y && x < b) told.(i)) then (
                  let p = phrase i span in
                  told.(i) <- span :: told.(i);
                  let key = (kind, Lfm_base.Utf8.lowercase p) in
                  if not (Hashtbl.mem seen key) then begin
                    Hashtbl.replace seen key ();
                    out := { text = i; kind; phrase = p; count = 1 } :: !out
                  end))
              spans)
          r.(k)
      in
      if List.mem Stock kinds then first Stock 0;
      if List.mem Marked kinds then first Marked 1;
      if List.mem Repeated kinds then
        for k = 4 to Array.length r - 1 do
          match
            List.concat (Array.to_list (Array.mapi (fun i s -> List.map (fun x -> (i, x)) s) r.(k)))
          with
          | (i, span) :: _ as uses when List.length uses >= 2 ->
              out :=
                { text = i; kind = Repeated; phrase = phrase i span; count = List.length uses }
                :: !out
          | _ -> ()
        done;
      (if List.mem Unsourced kinds then
         let lang = Lfm_base.Lang_tag.primary lang in
         Array.iteri
           (fun i claims ->
             if claims <> [] then
               let sentences = Split.sentences ~lang texts.(i) in
               let inside (a, b) (x, _) = x >= a && x < b in
               List.iter
                 (fun s ->
                   match List.filter (inside s) claims with
                   | c :: _ when not (List.exists (inside s) r.(3).(i)) ->
                       let p = phrase i c in
                       let key = (Unsourced, Lfm_base.Utf8.lowercase p) in
                       if not (Hashtbl.mem seen key) then begin
                         Hashtbl.replace seen key ();
                         out := { text = i; kind = Unsourced; phrase = p; count = 1 } :: !out
                       end
                   | _ -> ())
                 sentences)
           r.(2));
      List.stable_sort (fun a b -> compare a.text b.text) (List.rev !out)

let claims ~lang texts =
  match matches ~lang texts with
  | None -> Array.make (List.length texts) None
  | Some r ->
      let texts = Array.of_list texts in
      Array.mapi
        (fun i -> function (a, b) :: _ -> Some (String.sub texts.(i) a (b - a)) | [] -> None)
        r.(2)

let quote = Lfm_base.Text.quote

let message h =
  match h.kind with
  | Stock -> Printf.sprintf "%s is a stock phrase of generated text." (quote h.phrase)
  | Marked -> Printf.sprintf "%s is a word generated text overuses." (quote h.phrase)
  | Repeated ->
      Printf.sprintf "%s and %d more like it: a construction generated text repeats."
        (quote h.phrase) (h.count - 1)
  | Unsourced ->
      Printf.sprintf "%s claims what research shows without naming a source." (quote h.phrase)

let fix = function
  | Stock -> "Say the specific thing it stands for, or cut it."
  | Marked ->
      "Say plainly what is meant; readers and reviewers take the word as a sign of generated text."
  | Repeated -> "Keep the one that matters and say the others directly."
  | Unsourced ->
      "Name the study or expert that shows it, or state it as your own claim with its evidence."

let findings ?kinds ~lang texts =
  let lines = Array.of_list (List.map fst texts) in
  List.map
    (fun h -> (lines.(h.text), message h, fix h.kind))
    (scan ?kinds ~lang (List.map snd texts))

let%test "every language's vocabulary folds to ASCII, so names no capital letter" =
  List.for_all
    (fun (lang, t) ->
      Fold.refused
        (Fold.patterns
           [
             words t.habits;
             words (t.stock @ t.tells);
             words t.repeated;
             words t.unsourced;
             sources lang;
           ])
      = [])
    all

let%test "the eight languages, each with habits; marked words are habits" =
  languages = [ "de"; "en"; "es"; "fr"; "it"; "nl"; "pl"; "pt" ]
  && List.for_all
       (fun (_, t) -> t.habits <> [] && List.for_all (fun m -> List.mem m t.habits) t.marked)
       all

let%test "a deliverable's tells: stock phrases, marked words, repeats, unsourced claims" =
  let kinds hs = List.map (fun h -> (h.text, h.kind, h.phrase)) hs in
  kinds
    (scan ~lang:"en-GB"
       [
         "Without further ado, we delve into the tapestry of data.";
         "It is effortless. Setup is effortless too.";
         "Studies show it works. Studies show it works, according to the 2025 survey.";
       ])
  = [
      (0, Stock, "Without further ado");
      (0, Stock, "delve into");
      (0, Marked, "tapestry");
      (1, Repeated, "effortless");
      (2, Unsourced, "Studies show");
    ]
  && scan ~lang:"en" [ "The guide explains the export format. It took effort." ] = []
  && scan ~lang:"ja" [ "Without further ado" ] = []
  && scan ~kinds:[ Marked ] ~lang:"en" [ "Without further ado, we delve in." ]
     |> List.map (fun h -> h.kind)
     = [ Marked ]

let%test "claims are found whatever sources a text names" =
  claims ~lang:"de" [ "Studien zeigen das [1]."; "Wir haben es gemessen." ]
  = [| Some "Studien zeigen"; None |]
