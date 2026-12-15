(* The brief a page is built from (section 12): the research it stands on (its site's _research/ and
   its own research/) and its concept.md over its site's. Neither is a build input: their findings
   join the report so both stay exact as they grow, and their state decides the page's phase. *)
open Lfm_base
module D = Lfm_site.Discover
module R = Lfm_research.Research
module RC = Lfm_research.Research_check
module CC = Lfm_concept.Concept_check

type phase = Research | Design | Implementation | Built

type page = {
  path : string;  (** The page's path, ["/pricing"]. *)
  dir : string;
  research : RC.summary;
  research_findings : int;  (** research.* findings on what it stands on. *)
  concept : CC.summary option;  (** [None]: the page has no concept.md of its own. *)
  starter : bool;  (** page.html is still the one lfm init wrote. *)
  in_site : bool;  (** It belongs to a site, which may hold shared research in [_research/]. *)
  stores_only : bool;
  phase : phase;
}

let phase_name = function
  | Research -> "research"
  | Design -> "design"
  | Implementation -> "implementation"
  | Built -> "built"

let read_layer ~today ~layer dir =
  let text name = Fs.read (Filename.concat dir name) in
  let l, ds =
    RC.read ~today ~layer ~dir ?voices:(text R.voices_file) ?competitors:(text R.competitors_file)
      ()
  in
  let names = try Array.to_list (Sys.readdir dir) with Sys_error _ -> [] in
  (l, ds @ RC.strays ~dir names)

let starter dir =
  match Fs.read (Filename.concat dir "page.html") with
  | Some text -> text = Init.page_html
  | None -> false

(* The products a page plans in its concept's Deliverables: its folders in deliverables/, by name.
   A book plans its Spark in its own concept (rewrite/book.md §3), so it is not asked twice. *)
let deliverables dir =
  let d = Filename.concat dir "deliverables" in
  match Sys.readdir d with
  | names ->
      Array.to_list names
      |> List.filter (fun n ->
          n.[0] <> '.'
          && n.[0] <> '_'
          (* A book plans itself; a bundle is made of products planned on their own. *)
          && (not (List.mem (Lfm_deliver.Context.kind_of n) [ Some "book"; Some "bundle" ]))
          && try Sys.is_directory (Filename.concat d n) with Sys_error _ -> false)
      |> List.sort compare
  | exception Sys_error _ -> []

(* Whether every product the page sells goes to shops or stores, so the page itself is optional:
   a book always (its stores), any other kind when its config says [sell: shops]. *)
let stores_only ~(config : Lfm_site.Config.t) dir =
  let d = Filename.concat dir "deliverables" in
  let kinds =
    match Sys.readdir d with
    | names ->
        Array.to_list names
        |> List.filter (fun n ->
            n.[0] <> '.'
            && n.[0] <> '_'
            && try Sys.is_directory (Filename.concat d n) with Sys_error _ -> false)
    | exception Sys_error _ -> []
  in
  kinds <> []
  && List.for_all
       (fun k ->
         (* A book sells in its stores and a paper to no one: neither needs the page. *)
         k = "book" || k = "paper"
         ||
         match Lfm_site.Config.get config [ "deliverables"; k; "sell" ] with
         | Some { value = String "shops"; _ } -> true
         | _ -> false)
       kinds

(* Whether a relative link written in [file] names a regular file inside [root], links resolved. *)
let inside ~root ~file target =
  let real p = try Some (Unix.realpath p) with Unix.Unix_error _ -> None in
  match (real root, real (Filename.concat (Filename.dirname file) target)) with
  | Some r, Some p -> (
      Fs.is_under ~dir:r p
      &&
      match Unix.stat p with
      | { st_kind = S_REG; _ } -> true
      | _ | (exception Unix.Unix_error _) -> false)
  | _ -> false

(* [pages]: each page in scope with its effective intensity and rule levels. *)
let check ?(par = Lfm_par.sequential) ~today ~root
    (pages : (D.page * Intensity.t * (Rule_id.t -> Lfm_check.Page.level option) * bool) list) =
  let site_layer =
    Option.map (fun r -> read_layer ~today ~layer:R.Site (Filename.concat r "_research")) root
  in
  let site_concept =
    Option.bind root (fun r ->
        let f = Filename.concat r Lfm_concept.Concept.file in
        Option.map (fun t -> (f, t)) (Fs.read f))
  in
  let boundary = function Some r -> r | None -> "" in
  let seen = Hashtbl.create 64 in
  let once ds =
    List.filter
      (fun d ->
        let fresh = not (Hashtbl.mem seen d) in
        Hashtbl.replace seen d ();
        fresh)
      ds
  in
  (* Each page's brief on its own (its files read and judged), in parallel; findings said once,
     in page order. *)
  let results =
    Lfm_par.map par
      (fun ((p : D.page), intensity, level, stores_only) ->
        let own, own_findings =
          read_layer ~today ~layer:R.Page (Filename.concat p.dir "research")
        in
        let layers = { RC.site = Option.map fst site_layer; page = own } in
        let site_findings = match site_layer with Some (_, ds) -> ds | None -> [] in
        let research_ds = site_findings @ own_findings @ RC.stands_on layers in
        let concept_file = Filename.concat p.dir Lfm_concept.Concept.file in
        let concept, concept_ds =
          match Fs.read concept_file with
          | None -> (None, [])
          | Some text ->
              let root = match root with Some _ -> boundary root | None -> p.dir in
              let ds, s =
                CC.run ~research:layers ~intensity ~deliverables:(deliverables p.dir)
                  ~page_optional:stores_only
                  ~source:(fun ~file t -> inside ~root ~file t)
                  ~page:(concept_file, text) ?site:site_concept ()
              in
              (Some s, ds)
        in
        let research = RC.summary layers in
        let research_ds = Lfm_check.Page.leveled level research_ds
        and concept_ds = Lfm_check.Page.leveled level concept_ds in
        let starter = starter p.dir in
        let phase =
          if RC.empty research || research_ds <> [] then Research
          else if concept = None then Design
          else if starter then Implementation
          else Built
        in
        ( research_ds @ concept_ds,
          {
            path = p.path;
            dir = p.dir;
            research;
            research_findings = List.length research_ds;
            concept;
            starter;
            in_site = root <> None;
            stores_only;
            phase;
          } ))
      pages
  in
  (List.concat_map (fun (ds, _) -> once ds) results, List.map snd results)

(* ── For the report ── *)

let to_json (b : page) =
  let opt_day = function Some d -> `String (Lfm_research.Day.to_string d) | None -> `Null in
  `Assoc
    [
      ("page", `String b.path);
      ("phase", `String (phase_name b.phase));
      ( "research",
        `Assoc
          [
            ("voices", `Int b.research.voices);
            ("peers", `Int b.research.peers);
            ("platforms", `Int (List.length b.research.platforms));
            ("batches", `Int b.research.batches);
            ("latestBatch", opt_day b.research.latest);
            ("shortfalls", `List (List.map (fun s -> `String s) b.research.shortfalls));
          ] );
      ( "concept",
        match b.concept with
        | None -> `Null
        | Some c ->
            `Assoc
              [
                ("chosen", `String c.chosen);
                ("citedVoices", `Int c.voices);
                ("citedPeers", `Int c.peers);
                ("openQuestions", `Int c.open_questions);
              ] );
    ]
