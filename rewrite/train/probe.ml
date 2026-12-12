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
              Some (s "lang", group, ps)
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
            List.map (fun (b : Lfm_lang.Prose.block) -> b.text) (Lfm_lang.Prose.of_markdown text) )
      else None)
    (List.sort compare (Array.to_list (Sys.readdir dir)))

let mean l =
  match l with [] -> nan | _ -> List.fold_left ( +. ) 0. l /. float_of_int (List.length l)

let frac p l =
  match l with
  | [] -> nan
  | _ -> float_of_int (List.length (List.filter p l)) /. float_of_int (List.length l)

let median l = match List.sort compare l with [] -> nan | s -> List.nth s (List.length s / 2)

let () =
  let corpus = ref (Filename.concat (Sys.getenv "HOME") ".cache/lfm-corpus") and extra = ref [] in
  let rows_file = ref None in
  let rec args = function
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
    (fun (lang, group, ps) ->
      if lang = "de" || lang = "en" then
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
              mean t.steps;
            |]
          in
          let k = (lang, group) in
          Hashtbl.replace rows k (v :: Option.value (Hashtbl.find_opt rows k) ~default:[]))
    docs;
  Option.iter
    (fun f ->
      Out_channel.with_open_text f (fun oc ->
          Hashtbl.iter
            (fun (lang, group) vs ->
              List.iter
                (fun v ->
                  Printf.fprintf oc "%s\t%s\t%s\n" lang group
                    (String.concat "\t" (Array.to_list (Array.map (Printf.sprintf "%.4f") v))))
                vs)
            rows))
    !rows_file;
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
      Array.iteri (fun i _ -> Printf.printf " %10.2f" (median (List.map (fun v -> v.(i)) vs))) names;
      print_newline ())
    (List.sort compare (Hashtbl.fold (fun k v acc -> (k, v) :: acc) rows []))
