open Lfm_base

(* Keep the language and table order through parallel parsing. Errors discovered
   in the plan do not suppress the source checks on files that are present. *)
let load ~par ~(kind : Plan.kind) ~source ~concept ~dir ~read ~output ~add planned_rows =
  let noun = String.lowercase_ascii kind.file in
  let reserved = [ Fonts.folder; "images" ] in
  let entries = Fs.entries dir in
  let langs =
    List.filter
      (fun n ->
        let p = Filename.concat dir n in
        Fs.directory p
        && (not (List.mem n reserved))
        &&
        if Lang_tag.folder n then true
        else (
          add
            (Rule.at source p
               (Printf.sprintf "The folder %s is no language." (Text.quote n))
               ~fix:
                 "Name each language folder by its tag (en, de, pt-br) and keep pictures in \
                  images/ and faces in fonts/.");
          false))
      entries
  in
  if langs = [] then
    add
      (Rule.at source dir
         (Printf.sprintf "deliverables/%s has no language folder." noun)
         ~fix:
           (Printf.sprintf
              "Write each %s as Markdown in a folder per language, such as en/%s.md and de/%s.md."
              noun kind.example kind.example));
  let planned_in lang =
    List.filter_map
      (fun (d : Plan.planned) ->
        if d.langs = [] || List.mem (Lang_tag.primary lang) d.langs || List.mem lang d.langs then
          Some d.key
        else None)
      planned_rows
  in
  let all_planned = List.map (fun (d : Plan.planned) -> d.key) planned_rows in
  let wanted =
    List.concat_map
      (fun lang ->
        let dir = Filename.concat dir lang in
        let files =
          List.filter_map
            (fun f ->
              if Filename.check_suffix f ".md" then Some (Filename.chop_suffix f ".md") else None)
            (Fs.entries dir)
        in
        let planned = planned_in lang in
        List.iter
          (fun k ->
            if not (List.mem k files) then
              add
                (Rule.at source dir
                   (Printf.sprintf "%s has no %s.md." lang k)
                   ~fix:
                     (Printf.sprintf
                        "Every language needs every %s of the concept; %s, or plan it out of the \
                         concept."
                        noun kind.translate)))
          planned;
        let unplanned = List.filter (fun k -> not (List.mem k planned)) files in
        List.iter
          (fun k ->
            add
              (Rule.at concept
                 (Filename.concat dir (k ^ ".md"))
                 (if List.mem k all_planned then
                    Printf.sprintf "%s/%s.md is not planned in %s: its Languages leave %s out." lang
                      k lang lang
                  else Printf.sprintf "%s/%s.md is not in the concept's %s table." lang k kind.files)
                 ~fix:
                   (Printf.sprintf
                      "Plan every %s in the concept with the languages it is in, or remove the \
                       file."
                      noun)))
          unplanned;
        List.map (fun k -> (lang, k)) (List.filter (fun k -> List.mem k files) planned @ unplanned))
      langs
  in
  let parsed =
    Lfm_par.map par
      (fun (lang, key) ->
        let file = Filename.concat (Filename.concat dir lang) (key ^ ".md") in
        (file, lang, key, Option.map (read ~key ~lang ~file) (Fs.read file)))
      wanted
  in
  let errors = ref false in
  let error d =
    errors := true;
    add d
  in
  let documents =
    List.filter_map
      (function
        | file, _, _, None ->
            error
              (Rule.at source file "The file cannot be read."
                 ~fix:"Make the file readable inside the project.");
            None
        | file, lang, key, Some (doc, problems) ->
            List.iter
              (fun (p : Lfm_lang.Markdown.problem) ->
                error (Rule.at source file ~line:p.line p.message ~fix:p.hint))
              problems;
            Some (file, lang, key, doc))
      parsed
  in
  (* Identical output names collide within one language's ZIP. The latest
     document with that name is the one the next collision refers to. *)
  let seen = Hashtbl.create 8 in
  List.iter
    (fun (file, lang, key, doc) ->
      match output doc with
      | None -> ()
      | Some name ->
          (match Hashtbl.find_opt seen (lang, name) with
          | Some other ->
              error
                (Rule.at source file ~line:1
                   (Printf.sprintf "%s has the title of %s, so both would be one file." key other)
                   ~fix:(Printf.sprintf "Give every %s of a language its own title." noun))
          | None -> ());
          Hashtbl.replace seen (lang, name) key)
    documents;
  (langs, List.map (fun (_, _, _, doc) -> doc) documents, !errors)
