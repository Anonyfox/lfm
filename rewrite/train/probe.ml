(* Probes the reader model's counts across groups of text, to see which separate what before any
   rule reads them (rewrite/storytelling.md §7): human books and web text, generated text from the
   copy.machine corpus, and any folder of Markdown chapters named on the command line.

     dune exec rewrite/train/probe.exe -- [--corpus DIR] [NAME:LANG:FOLDER ...] *)
open Lfm_base
module C = Lfm_lang.Cohesion

let corpus_docs dir =
  let files sub =
    let d = Filename.concat dir sub in
    if Sys.file_exists d then
      List.map (Filename.concat d)
        (List.filter (fun f -> Filename.check_suffix f ".jsonl") (Array.to_list (Sys.readdir d)))
    else []
  in
  List.concat_map
    (fun path ->
      List.filter_map
        (fun line ->
          match Json.of_string line with
          | Ok (`Assoc l) ->
              let s k = match List.assoc_opt k l with Some (`String v) -> v | _ -> "" in
              let ps =
                match List.assoc_opt "paragraphs" l with
                | Some (`List ps) -> List.filter_map (function `String p -> Some p | _ -> None) ps
                | _ -> []
              in
              let group =
                if s "source" = "generated" then "generated " ^ s "genre"
                else if s "source" = "gutenberg" then "human book"
                else "human web"
              in
              Some (s "lang", group, s "ref", ps)
          | _ -> None)
        (String.split_on_char '\n' (Option.value ~default:"" (Fs.read path))))
    (files "human" @ files "generated")

let folder_docs name lang dir =
  List.filter_map
    (fun f ->
      if Filename.check_suffix f ".md" then
        let text = Option.value ~default:"" (Fs.read (Filename.concat dir f)) in
        Some
          ( lang,
            name,
            Filename.remove_extension f,
            List.map (fun (b : Lfm_lang.Prose.block) -> b.text) (Lfm_lang.Prose.of_markdown text) )
      else None)
    (List.sort compare (Array.to_list (Sys.readdir dir)))

let mean l =
  match l with [] -> nan | _ -> List.fold_left ( +. ) 0. l /. float_of_int (List.length l)

let frac p l =
  match l with
  | [] -> nan
  | _ -> float_of_int (List.length (List.filter p l)) /. float_of_int (List.length l)

(* A rating's curve over the text's passages of 150 words or more. *)
let curve sc (t : C.t) =
  List.filter_map
    (fun (p : C.passage) -> if p.rated >= 30 then List.assoc_opt sc p.ratings else None)
    t.passages

(* How much the curve moves from passage to passage: the spread of its steps (Berger et al.). *)
let volatility l =
  let rec steps = function a :: (b :: _ as r) -> (b -. a) :: steps r | _ -> [] in
  match steps l with
  | [] | [ _ ] -> nan
  | d ->
      let m = mean d in
      sqrt (mean (List.map (fun x -> (x -. m) ** 2.) d))

let spread l =
  match l with [] -> nan | _ -> List.fold_left max neg_infinity l -. List.fold_left min infinity l

let median l = match List.sort compare l with [] -> nan | s -> List.nth s (List.length s / 2)

let () =
  let corpus = ref (Filename.concat (Sys.getenv "HOME") ".cache/lfm-corpus") and extra = ref [] in
  let rows_file = ref None and bands_file = ref None in
  let rec args = function
    | "--bands" :: f :: rest ->
        bands_file := Some f;
        args rest
    | "--rows" :: f :: rest ->
        rows_file := Some f;
        args rest
    | "--corpus" :: d :: rest ->
        corpus := d;
        args rest
    | spec :: rest ->
        (match String.split_on_char ':' spec with
        | [ name; lang; dir ] -> extra := (name, lang, dir) :: !extra
        | _ -> failwith ("not NAME:LANG:FOLDER: " ^ spec));
        args rest
    | [] -> ()
  in
  args (List.tl (Array.to_list Sys.argv));
  let docs =
    corpus_docs !corpus @ List.concat_map (fun (n, l, d) -> folder_docs n l d) (List.rev !extra)
  in
  let rows = Hashtbl.create 64 in
  List.iter
    (fun (lang, group, id, ps) ->
      if List.mem lang Lfm_lang.Freq.languages then
        let t = C.measure ~lang ps in
        if t.words >= 300 && t.pairs >= 10 then
          let per1k n = 1000. *. float_of_int n /. float_of_int t.words in
          let share n = float_of_int n /. float_of_int t.pairs in
          let conn k = per1k (List.assoc k t.connectives) in
          let v =
            [|
              float_of_int t.words /. float_of_int t.sentences;
              share t.linked;
              share t.pronoun_linked;
              share (t.pairs - t.linked - t.pronoun_linked);
              100. *. float_of_int t.restated /. float_of_int t.sentences;
              conn Causal;
              conn Contrast;
              conn Temporal;
              conn Consequence;
              per1k t.restating;
              float_of_int t.echoes /. float_of_int (max 1 t.content);
              mean t.similar;
              frac (fun x -> x < 0.15) t.similar;
              frac (fun x -> x > 0.8) t.similar;
              mean (List.filter_map (fun (p : C.passage) -> p.step) t.passages);
              mean (curve Lfm_lang.Norms.Valence t);
              volatility (curve Lfm_lang.Norms.Valence t);
              spread (curve Lfm_lang.Norms.Valence t);
              mean (curve Lfm_lang.Norms.Arousal t);
              volatility (curve Lfm_lang.Norms.Arousal t);
              mean (curve Lfm_lang.Norms.Concreteness t);
              mean (curve Lfm_lang.Norms.Imageability t);
              mean (curve Lfm_lang.Norms.Dominance t);
            |]
          in
          let k = (lang, group) in
          Hashtbl.replace rows k ((id, v) :: Option.value (Hashtbl.find_opt rows k) ~default:[]))
    docs;
  Option.iter
    (fun f ->
      Out_channel.with_open_text f (fun oc ->
          Hashtbl.iter
            (fun (lang, group) vs ->
              List.iter
                (fun (id, v) ->
                  Printf.fprintf oc "%s\t%s\t%s\t%s\n" lang group id
                    (String.concat "\t" (Array.to_list (Array.map (Printf.sprintf "%.4f") v))))
                vs)
            rows))
    !rows_file;
  (* The reference ranges lfm ships: percentiles of human text, by kind (fiction from the novel
     samples, prose from human web text) and language; statistics only. *)
  Option.iter
    (fun f ->
      let kinds = [ ("fiction", "ref"); ("prose", "human web") ] in
      let measures =
        [
          ("words_per_sentence", 0);
          ("echo", 10);
          ("speed", 14);
          ("contrast", 6);
          ("temporal", 7);
          ("restating", 9);
          ("valence", 15);
          ("valence_swing", 16);
          ("arousal", 18);
          ("concreteness", 20);
        ]
      in
      let pct l q =
        let a = Array.of_list (List.sort compare (List.filter (fun x -> not (Float.is_nan x)) l)) in
        if Array.length a = 0 then nan
        else a.(min (Array.length a - 1) (int_of_float (q *. float_of_int (Array.length a))))
      in
      Out_channel.with_open_text f (fun oc ->
          output_string oc
            "(* Generated by rewrite/train/probe.exe --bands from human text: public-domain novels \
             (fiction, 128 books, at most 8 samples each) and the copy.machine corpus's human web \
             text (prose). Percentiles 2.5, 50 and 97.5; no text. *)\n\n\
             let samples = [\n";
          List.iter
            (fun (kind, group) ->
              List.iter
                (fun lang ->
                  match Hashtbl.find_opt rows (lang, group) with
                  | Some vs when List.length vs >= 30 ->
                      Printf.fprintf oc "  (%S, %S, %d);\n" kind lang (List.length vs)
                  | _ -> ())
                Lfm_lang.Freq.languages)
            kinds;
          output_string oc "]\n\nlet bands = [\n";
          List.iter
            (fun (kind, group) ->
              List.iter
                (fun lang ->
                  match Hashtbl.find_opt rows (lang, group) with
                  | Some vs when List.length vs >= 30 ->
                      List.iter
                        (fun (m, i) ->
                          let l = List.map (fun (_, v) -> v.(i)) vs in
                          Printf.fprintf oc "  (%S, %S, %S, (%.4f, %.4f, %.4f));\n" kind lang m
                            (pct l 0.025) (pct l 0.5) (pct l 0.975))
                        measures
                  | _ -> ())
                Lfm_lang.Freq.languages)
            kinds;
          output_string oc "]\n"))
    !bands_file;
  let names =
    [|
      "words/sent";
      "linked";
      "pron";
      "unlinked";
      "restated%";
      "causal";
      "contrast";
      "temporal";
      "conseq";
      "restate";
    |]
  in
  Printf.printf "%-4s %-22s %4s" "lang" "group" "n";
  Array.iter (Printf.printf " %10s") names;
  print_newline ();
  List.iter
    (fun ((lang, group), vs) ->
      Printf.printf "%-4s %-22s %4d" lang group (List.length vs);
      Array.iteri
        (fun i _ -> Printf.printf " %10.2f" (median (List.map (fun (_, v) -> v.(i)) vs)))
        names;
      print_newline ())
    (List.sort compare (Hashtbl.fold (fun k v acc -> (k, v) :: acc) rows []))
