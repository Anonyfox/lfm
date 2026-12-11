(* lfm check on a text file (section 7): the copy rules on its prose, each finding at the line its
   block starts on. A file has no lfm.json, so the project's bans, requirements and allowances do
   not apply; its language is the one given, else German or English by their function words. *)
open Lfm_base

let check_blocks ?lang ?(copy = Page.no_copy) ?(justified = [])
    (blocks : (string * Diagnostic.location) list) =
  let blocks = Array.of_list blocks in
  let texts = Array.map fst blocks in
  let lang =
    match lang with
    | Some l when l <> "" -> Copy_engine.language l ""
    | _ -> Copy_engine.language "" (String.concat " " (Array.to_list texts))
  in
  let at k = snd blocks.(k) in
  let found = ref [] in
  let add rule k message ~fix = found := Rule.report rule ~at:(at k) message ~fix :: !found in
  (* The shared engine's rules and the tells, with the project's allowances. *)
  List.iter
    (fun (h : Copy_engine.hit) ->
      let r, message, fix = Copy_rules.engine_finding h in
      add r h.block message ~fix)
    (match Copy_engine.analyze ~allow:copy.allow ~lang texts with
    | Ok hs -> hs
    | Error e ->
        found :=
          Rule.report Base_rules.internal
            ("The copy rules could not read the text: " ^ e)
            ~fix:"Report this to lfm with the file."
          :: !found;
        []);
  (* The project's bans; one scoped to a page's selector has no meaning outside its page. *)
  (* Copy whose author documented a reason: only what no reason excuses. *)
  (if justified <> [] then
     let j = Array.of_list justified in
     match Copy_engine.analyze ~lang (Array.map fst j) with
     | Ok hs ->
         List.iter
           (fun (h : Copy_engine.hit) ->
             Option.iter
               (fun (r, message, fix) ->
                 found := Rule.report r ~at:(snd j.(h.block)) message ~fix :: !found)
               (Copy_rules.unexcused h))
           hs
     | Error _ -> ());
  List.iter
    (fun (b : Page.ban) ->
      if b.scope = None then
        match Copy_engine.bans [ b.ban ] texts with
        | Ok hits ->
            List.iter
              (fun (_, k, wording) ->
                let message, fix = Copy_rules.ban_message b wording in
                add (Copy_rules.ban_rule b) k message ~fix)
              hits
        | Error _ -> ())
    copy.bans;
  (* Placeholders. *)
  List.iter
    (fun (k, m) ->
      add Copy_rules.placeholder k
        (Printf.sprintf "Placeholder text left in the file: %s." (Text.quote m))
        ~fix:Copy_rules.placeholder_fix)
    (Copy_rules.placeholders texts);
  (* Triplet endings past ten, as for one page. *)
  (let sentences =
     List.concat
       (List.mapi
          (fun k t -> List.map (fun s -> (k, s)) (Site.site_sentences t))
          (Array.to_list texts))
   in
   let ends =
     List.filter_map
       (fun ((k, s), e) -> if e then Some (k, s) else None)
       (List.combine sentences (Site.triplet_endings (List.map snd sentences)))
   in
   let total = List.length ends in
   if total > 10 then
     List.iter
       (fun (k, s) ->
         add Site.triplets k
           (Site.triplet_message ~total ~scope:"this file" ~limit:10 s)
           ~fix:Site.triplet_fix)
       ends);
  (* copy.machine. *)
  (match Lfm_lang.Machine.analyze [ (lang, Array.to_list texts) ] with
  | Ok [ r ] ->
      Option.iter
        (fun ((where : Diagnostic.location), message, fix) ->
          found := Rule.report Site.machine ~at:where message ~fix :: !found)
        (Site.machine_finding ~justify:false r (Array.mapi (fun k t -> (t, at k)) texts))
  | Ok _ -> ()
  | Error e ->
      found :=
        Rule.report Base_rules.internal
          ("copy.machine could not read the text: " ^ e)
          ~fix:"Report this to lfm with the file that caused it."
        :: !found);
  List.sort (fun (a : Diagnostic.t) (b : Diagnostic.t) -> compare a.location b.location) !found

let check ~file ?lang (blocks : Lfm_lang.Prose.block list) =
  check_blocks ?lang
    (List.map
       (fun (b : Lfm_lang.Prose.block) -> (b.text, Diagnostic.file ~line:b.line file))
       blocks)

(* ── Tests ── *)

let%test "a text file gets the copy rules at the lines of its blocks" =
  let md =
    "# Notes\n\nUnlock your full potential with our course.\n\nLorem ipsum dolor sit amet.\n"
  in
  let found = check ~file:"notes.md" ~lang:"en" (Lfm_lang.Prose.of_markdown md) in
  let has rule line =
    List.exists
      (fun (d : Diagnostic.t) ->
        Rule_id.to_string d.rule = rule
        && match d.location with Some { at = Some p; _ } -> p.line = line | _ -> false)
      found
  in
  has "copy.tells" 3 && has "copy.placeholder" 5
