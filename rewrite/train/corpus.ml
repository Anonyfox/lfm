(* The corpus copy.machine is fitted on (design section 13), rebuilt from public sources. Never shipped.

     dune exec rewrite/train/corpus.exe -- fetch [--small] [--out DIR]

   Writes one JSON line per document to DIR/human/<source>-<lang>.jsonl (default
   ~/.cache/lfm-corpus): {"source", "lang", "group", "genre", "label", "ref", "paragraphs"}. label 0
   is human, 1 generated (COLING's older models). Each source is a group: evaluation holds out whole
   groups. The repository keeps the manifest (rewrite/train/manifest.jsonl): every document's source,
   reference and BLAKE2 hash, so the same corpus can be fetched again and checked. *)
open Lfm_base

let langs = [ "en"; "de"; "fr"; "es"; "it"; "pt"; "nl"; "pl" ]
let api = "https://datasets-server.huggingface.co"

type doc = {
  source : string;
  lang : string;
  group : string;
  genre : string;  (** encyclopedia, web, book, mixed: the genres lfm checks are tagged. *)
  label : int;
  reference : string;  (** Where it came from: dataset, config, split and row. *)
  paragraphs : string list;
}

let words s = List.length (Lfm_lang.Machine.words s)

(* Percent-encoding for query values: everything but unreserved characters. *)
let enc s =
  let b = Buffer.create (String.length s * 3) in
  String.iter
    (fun c ->
      match c with
      | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.' | '~' -> Buffer.add_char b c
      | c -> Buffer.add_string b (Printf.sprintf "%%%02X" (Char.code c)))
    s;
  Buffer.contents b

(* ── Cleaning ── *)

let collapse s =
  String.concat " "
    (List.filter (( <> ) "")
       (String.split_on_char ' ' (String.map (function '\n' | '\t' | '\r' -> ' ' | c -> c) s)))

(* Blocks between blank lines (hard-wrapped lines joined), without lists, tables and boilerplate.
   Short blocks stay: copy.machine itself decides what is running prose (Machine.prose), the same
   way for human and generated text. *)
let prose text =
  let lines = String.split_on_char '\n' (String.concat "\n" (String.split_on_char '\r' text)) in
  let blocks = ref [] and cur = ref [] in
  let flush () =
    if !cur <> [] then blocks := String.concat " " (List.rev !cur) :: !blocks;
    cur := []
  in
  List.iter (fun l -> if String.trim l = "" then flush () else cur := String.trim l :: !cur) lines;
  flush ();
  List.rev !blocks |> List.map collapse
  |> List.filter (fun p ->
      words p > 0
      && (not
            (String.starts_with ~prefix:"*" p || String.starts_with ~prefix:"-" p
           || String.starts_with ~prefix:"|" p))
      && not
           (Text.contains p "http" || Text.contains p "Gutenberg" || Text.contains p "©"
          || Text.contains p "cookie"))

(* Single newlines separate paragraphs in Wikipedia and C4 rows. *)
let lines_as_paragraphs text = String.concat "\n\n" (String.split_on_char '\n' text)

(* ── Fetching ── *)

let get io url =
  let rec attempt k =
    match Lfm_net.Http.get io ~timeout:60. [ url ] with
    | [ { status = 200; body = Ok b; _ } ] -> (
        match Json.of_string b with
        | Ok (`Assoc l as j) when not (List.mem_assoc "error" l) -> Ok j
        | Ok (`Assoc l) when k < 6 ->
            (* "The dataset index is loading": the service builds it on demand. *)
            ignore l;
            Eio_unix.sleep 20.;
            attempt (k + 1)
        | Ok _ -> Error ("no rows: " ^ url)
        | Error e -> Error e)
    | [ { status; _ } ] when k < 6 && (status = 429 || status >= 500 || status = 0) ->
        Eio_unix.sleep (5. *. float (k + 1));
        attempt (k + 1)
    | [ r ] -> Error (Printf.sprintf "HTTP %d for %s" r.status url)
    | _ -> Error url
  in
  attempt 0

let rows io ~dataset ~config ~split ?where ~offset ~length () =
  let base =
    match where with
    | None ->
        Printf.sprintf "%s/rows?dataset=%s&config=%s&split=%s" api (enc dataset) (enc config)
          (enc split)
    | Some w ->
        Printf.sprintf "%s/filter?dataset=%s&config=%s&split=%s&where=%s" api (enc dataset)
          (enc config) (enc split) (enc w)
  in
  match get io (Printf.sprintf "%s&offset=%d&length=%d" base offset length) with
  | Error e -> Error e
  | Ok j ->
      let total =
        match j with
        | `Assoc l -> ( match List.assoc_opt "num_rows_total" l with Some (`Int n) -> n | _ -> 0)
        | _ -> 0
      in
      let rows =
        match j with
        | `Assoc l -> (
            match List.assoc_opt "rows" l with
            | Some (`List rs) ->
                List.filter_map
                  (function
                    | `Assoc r -> (
                        match (List.assoc_opt "row_idx" r, List.assoc_opt "row" r) with
                        | Some (`Int i), Some (`Assoc row) -> Some (i, row)
                        | _ -> None)
                    | _ -> None)
                  rs
            | _ -> [])
        | _ -> []
      in
      Ok (total, rows)

let field row k =
  match List.assoc_opt k row with
  | Some (`String s) -> s
  | Some (`Int i) -> string_of_int i
  | _ -> ""

(* [n] rows spread evenly over the split, fetched [per] at a time from [n / per] places. *)
let sample io ~dataset ~config ~split ?where ~n ~per () =
  match rows io ~dataset ~config ~split ?where ~offset:0 ~length:1 () with
  | Error e -> Error e
  | Ok (total, _) ->
      let places = max 1 (n / per) in
      let step = max per (total / places) in
      let all = ref [] in
      for k = 0 to places - 1 do
        let offset = (k * step) + (step / 3) in
        if offset < total then
          match rows io ~dataset ~config ~split ?where ~offset ~length:per () with
          | Ok (_, rs) -> all := List.rev_append rs !all
          | Error e -> prerr_endline ("  skipped: " ^ e)
      done;
      Ok (List.rev !all)

(* ── Sources ── *)

let wikipedia io ~n lang =
  sample io ~dataset:"wikimedia/wikipedia" ~config:("20231101." ^ lang) ~split:"train" ~n ~per:10 ()
  |> Result.map
       (List.filter_map (fun (i, row) ->
            let ps = prose (lines_as_paragraphs (field row "text")) in
            if List.fold_left (fun a p -> a + words p) 0 ps < 150 then None
            else
              Some
                {
                  source = "wikipedia";
                  lang;
                  group = "wikipedia-" ^ lang;
                  genre = "encyclopedia";
                  label = 0;
                  reference = Printf.sprintf "wikimedia/wikipedia 20231101.%s train %d" lang i;
                  paragraphs = ps;
                }))

let c4 io ~n lang =
  (* Crawled in 2019: written by people, and the web copy lfm checks. *)
  let config = if lang = "en" then "en" else lang in
  sample io ~dataset:"allenai/c4" ~config ~split:"validation" ~n ~per:10 ()
  |> Result.map
       (List.filter_map (fun (i, row) ->
            let text = field row "text" in
            let lines =
              List.filter (fun l -> String.trim l <> "") (String.split_on_char '\n' text)
            in
            let ps = prose (lines_as_paragraphs text) in
            if List.fold_left (fun a p -> a + words p) 0 ps < 150 then None
            else if Lfm_train.Gopher.judge ~lines ~paragraphs:lines <> Keep then None
            else
              Some
                {
                  source = "c4";
                  lang;
                  group = "c4-" ^ lang;
                  genre = "web";
                  label = 0;
                  reference =
                    Printf.sprintf "allenai/c4 %s validation %d (%s)" config i (field row "url");
                  paragraphs = ps;
                }))

let gutenberg io ~n lang =
  (* Each book a document of its own, its front and back matter left out. *)
  sample io ~dataset:"manu/project_gutenberg" ~config:"default" ~split:lang ~n ~per:1 ()
  |> Result.map
       (List.filter_map (fun (i, row) ->
            let ps = prose (field row "text") in
            let k = List.length ps in
            let ps = List.filteri (fun j _ -> j >= k / 10 && j < k - (k / 10)) ps in
            (* At most four windows from one book, so no book outweighs a source. *)
            let rec take acc n = function
              | p :: r when n < 2000 -> take (p :: acc) (n + words p) r
              | _ -> List.rev acc
            in
            let ps = take [] 0 ps in
            if List.fold_left (fun a p -> a + words p) 0 ps < 150 then None
            else
              Some
                {
                  source = "gutenberg";
                  lang;
                  group = "gutenberg-" ^ lang;
                  genre = "book";
                  label = 0;
                  reference =
                    Printf.sprintf "manu/project_gutenberg %s %d (pg %s)" lang i (field row "id");
                  paragraphs = ps;
                }))

let coling io ~n lang =
  (* Human texts of every sub-source, and the older models' texts for the older profile. *)
  List.concat_map
    (fun label ->
      match
        sample io ~dataset:"Jinyan1/COLING_2025_MGT_multingual" ~config:"default" ~split:"dev"
          ~where:(Printf.sprintf "\"lang\"='%s' AND \"label\"=%d" lang label)
          ~n ~per:20 ()
      with
      | Error e ->
          prerr_endline ("  coling " ^ lang ^ ": " ^ e);
          []
      | Ok rs ->
          List.filter_map
            (fun (i, row) ->
              let ps = prose (field row "text") in
              if List.fold_left (fun a p -> a + words p) 0 ps < 150 then None
              else
                let sub = field row "sub_source" in
                Some
                  {
                    source = "coling";
                    lang;
                    group = Printf.sprintf "coling-%s-%s" (field row "source") sub;
                    genre = "mixed";
                    label;
                    reference =
                      Printf.sprintf "COLING_2025_MGT dev %d (%s, %s)" i sub (field row "model");
                    paragraphs = ps;
                  })
            rs)
    [ 0; 1 ]

(* Template text: a paragraph two or more pages of one sample share is the site's, not its author's.
   It leaves every page; a page left with under 150 words leaves the sample. *)
let without_boilerplate docs =
  let seen = Hashtbl.create 1024 in
  List.iter
    (fun d ->
      List.iter
        (fun p -> Hashtbl.replace seen p (1 + Option.value ~default:0 (Hashtbl.find_opt seen p)))
        (List.sort_uniq compare d.paragraphs))
    docs;
  List.filter_map
    (fun d ->
      let ps = List.filter (fun p -> Hashtbl.find seen p < 2) d.paragraphs in
      if List.fold_left (fun a p -> a + words p) 0 ps < 150 then None
      else Some { d with paragraphs = ps })
    docs

(* ── Output ── *)

let json d =
  `Assoc
    [
      ("source", `String d.source);
      ("lang", `String d.lang);
      ("group", `String d.group);
      ("genre", `String d.genre);
      ("label", `Int d.label);
      ("ref", `String d.reference);
      ("paragraphs", `List (List.map (fun p -> `String p) d.paragraphs));
    ]

let hash d = Digest.BLAKE256.to_hex (Digest.BLAKE256.string (String.concat "\n\n" d.paragraphs))

let write out name docs =
  let path = Filename.concat out name in
  Fs.mkdir_p (Filename.dirname path);
  Fs.write_atomic path (String.concat "" (List.map (fun d -> Json.to_string (json d) ^ "\n") docs))

let fetch ~small ~out =
  let scale n = if small then max 2 (n / 15) else n in
  Eio_main.run @@ fun env ->
  let io =
    {
      Lfm_net.Http.net = (Eio.Stdenv.net env :> [ `Generic ] Eio.Net.ty Eio.Resource.t);
      clock = Eio.Stdenv.clock env;
    }
  in
  let manifest = ref [] in
  List.iter
    (fun lang ->
      List.iter
        (fun (name, f, n) ->
          Printf.printf "%s %s … %!" name lang;
          let docs =
            match f io ~n:(scale n) lang with
            | Ok d -> d
            | Error e ->
                prerr_endline e;
                []
          in
          let docs = List.sort_uniq (fun a b -> compare (hash a) (hash b)) docs in
          let docs = if name = "c4" then without_boilerplate docs else docs in
          Printf.printf "%d documents, %d words\n%!" (List.length docs)
            (List.fold_left
               (fun a d -> a + List.fold_left (fun a p -> a + words p) 0 d.paragraphs)
               0 docs);
          if docs <> [] then write out (Printf.sprintf "human/%s-%s.jsonl" name lang) docs;
          manifest :=
            List.rev_append
              (List.map
                 (fun d ->
                   `Assoc
                     [
                       ("ref", `String d.reference);
                       ("label", `Int d.label);
                       ("blake2", `String (hash d));
                     ])
                 docs)
              !manifest)
        [
          ("wikipedia", wikipedia, 1200);
          ("c4", c4, 800);
          ("gutenberg", gutenberg, 30);
          ("coling", (fun io ~n lang -> Ok (coling io ~n lang)), 600);
        ])
    langs;
  Fs.write_atomic "rewrite/train/manifest-human.jsonl"
    (String.concat "" (List.rev_map (fun j -> Json.to_string j ^ "\n") !manifest))

(* The Wikipedia rows the corpus holds for a language, read from its file: references never use them. *)
let corpus_rows ~out lang =
  let rows = Hashtbl.create 1024 in
  Option.iter
    (fun s ->
      List.iter
        (fun line ->
          match Json.of_string line with
          | Ok (`Assoc l) -> (
              match List.assoc_opt "ref" l with
              | Some (`String r) -> (
                  match List.rev (String.split_on_char ' ' r) with
                  | n :: _ -> Option.iter (fun i -> Hashtbl.replace rows i ()) (int_of_string_opt n)
                  | [] -> ())
              | _ -> ())
          | _ -> ())
        (String.split_on_char '\n' s))
    (Fs.read (Filename.concat out (Printf.sprintf "human/wikipedia-%s.jsonl" lang)));
  rows

(* Human reference texts for the predictability features (native/rust/assets/references/human-<lang>.txt):
   about [size] bytes of running prose per language from Wikipedia articles the corpus does not
   hold (its rows are read from the corpus and skipped), with their attribution. *)
let references ~out ~size =
  Eio_main.run @@ fun env ->
  let io =
    {
      Lfm_net.Http.net = (Eio.Stdenv.net env :> [ `Generic ] Eio.Net.ty Eio.Resource.t);
      clock = Eio.Stdenv.clock env;
    }
  in
  let sources = Buffer.create 4096 in
  Buffer.add_string sources
    "# Human reference texts\n\n\
     human-<lang>.txt are excerpts of Wikipedia articles (dump 2023-11-01, via the \
     wikimedia/wikipedia dataset), licensed CC BY-SA 4.0; their authors are listed in each \
     article's history. generic-<lang>.txt and current-<lang>.txt were written for lfm.\n";
  List.iter
    (fun lang ->
      let config = "20231101." ^ lang in
      match
        rows io ~dataset:"wikimedia/wikipedia" ~config ~split:"train" ~offset:0 ~length:1 ()
      with
      | Error e -> prerr_endline e
      | Ok (total, _) ->
          let taken = corpus_rows ~out lang in
          if Hashtbl.length taken = 0 then failwith ("no corpus for " ^ lang ^ ": fetch it first");
          let places = 400 and b = Buffer.create size in
          let step = total / places in
          Buffer.add_string sources (Printf.sprintf "\n## %s\n\n" lang);
          let k = ref 0 in
          while Buffer.length b < size && !k < places do
            let offset = (!k * step) + (2 * step / 3) in
            incr k;
            match
              rows io ~dataset:"wikimedia/wikipedia" ~config ~split:"train" ~offset ~length:1 ()
            with
            | Ok (_, [ (i, row) ]) when not (Hashtbl.mem taken i) ->
                let ps =
                  List.filter
                    (fun p -> words p >= 10)
                    (prose (lines_as_paragraphs (field row "text")))
                in
                if List.length ps >= 3 then begin
                  List.iter
                    (fun p ->
                      if Buffer.length b < size then (
                        Buffer.add_string b p;
                        Buffer.add_string b "\n\n"))
                    ps;
                  Buffer.add_string sources
                    (Printf.sprintf "- %s, %s\n" (field row "title") (field row "url"))
                end
            | _ -> ()
          done;
          Fs.write_atomic
            (Printf.sprintf "native/rust/assets/references/human-%s.txt" lang)
            (Buffer.contents b);
          Printf.printf "human-%s: %d bytes\n%!" lang (Buffer.length b))
    langs;
  Fs.write_atomic "native/rust/assets/references/SOURCES.md" (Buffer.contents sources)

let () =
  let args = List.tl (Array.to_list Sys.argv) in
  let home = Sys.getenv_opt "HOME" |> Option.value ~default:"." in
  let out = ref (Filename.concat home ".cache/lfm-corpus") and small = ref false in
  let rec parse = function
    | "--small" :: r ->
        small := true;
        parse r
    | "--out" :: d :: r ->
        out := d;
        parse r
    | [] -> ()
    | a :: _ ->
        prerr_endline ("unknown argument " ^ a);
        exit 2
  in
  match args with
  | "fetch" :: r ->
      parse r;
      fetch ~small:!small ~out:!out
  | [ "references" ] -> references ~out:!out ~size:16_000
  | _ ->
      prerr_endline "usage: corpus (fetch [--small] [--out DIR] | references)";
      exit 2
