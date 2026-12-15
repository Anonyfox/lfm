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
  let names = Fs.entries dir in
  (l, ds @ RC.strays ~dir names)

let starter dir =
  match Fs.read (Filename.concat dir "page.html") with
  | Some text -> text = Init.page_html
  | None -> false

(* The products a page plans in its concept's Deliverables: its folders in deliverables/, by name.
   A book plans its Spark in its own concept (rewrite/book.md §3), so it is not asked twice. *)
let products dir =
  let d = Filename.concat dir "deliverables" in
  Fs.entries d
  |> List.filter_map (fun id ->
      if id.[0] = '.' || id.[0] = '_' || not (Fs.directory (Filename.concat d id)) then None
      else Some (id, Lfm_deliver.Kind.of_id id))

let deliverables products =
  List.filter_map
    (function _, Some (Lfm_deliver.Kind.Book | Bundle) -> None | id, _ -> Some id)
    products

(* A paper has its own download page. Books default to stores, but an explicit
   sale on the page needs that page. Unknown folders cannot make it optional. *)
let stores_only ~config products =
  let optional (id, kind) =
    match kind with
    | None -> false
    | Some Lfm_deliver.Kind.Paper -> true
    | Some k -> (
        match Lfm_site.Config.get config [ "deliverables"; id; "sell" ] with
        | None -> k = Lfm_deliver.Kind.Book
        | Some { value = String "shops"; _ } -> true
        | _ -> false)
  in
  products <> [] && List.for_all optional products

(* Whether a relative link written in [file] names a regular file inside [root], links resolved. *)
let inside ~root ~file target =
  let real p = try Some (Fs.realpath p) with Unix.Unix_error _ -> None in
  match (real root, real (Filename.concat (Filename.dirname file) target)) with
  | Some r, Some p -> (
      Fs.is_under ~dir:r p
      &&
      match Fs.stat p with
      | { st_kind = S_REG; _ } -> true
      | _ | (exception Unix.Unix_error _) -> false)
  | _ -> false

(* [pages]: each page in scope with its effective intensity and rule levels. *)
let starters = Stage.create ()
let research = Stage.create ()
let checked = Stage.create ()
let unique = Stage.create ()
let shared = Stage.create ()

let check ?(par = Lfm_par.sequential) ~today ~root
    (pages :
      (D.page * Intensity.t * (Rule_id.t -> Lfm_check.Page.level option) * Lfm_site.Config.t) list)
    =
  let site_layer, site_concept =
    Stage.get shared "" (root, today) @@ fun () ->
    let site_layer =
      Option.map (fun r -> read_layer ~today ~layer:R.Site (Filename.concat r "_research")) root
    in
    let site_concept =
      Option.bind root (fun r ->
          let f = Filename.concat r Lfm_concept.Concept.file in
          Option.map (fun t -> (f, t)) (Fs.read f))
    in
    (site_layer, site_concept)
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
      (fun ((p : D.page), intensity, level, config) ->
        let starter = Stage.get starters p.dir () (fun () -> starter p.dir) in
        let own, own_findings =
          Stage.get research p.dir today (fun () ->
              read_layer ~today ~layer:R.Page (Filename.concat p.dir "research"))
        in
        let ds, brief =
          Stage.get checked p.dir (p, intensity, config, site_layer, site_concept, own, own_findings)
          @@ fun () ->
          let products = products p.dir in
          let stores_only = stores_only ~config products in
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
                  CC.run ~research:layers ~intensity ~deliverables:(deliverables products)
                    ~page_optional:stores_only
                    ~source:(fun ~file t -> inside ~root ~file t)
                    ~page:(concept_file, text) ?site:site_concept ()
                in
                (Some s, ds)
          in
          let research = RC.summary layers in
          let research_ds = Lfm_check.Page.leveled level research_ds
          and concept_ds = Lfm_check.Page.leveled level concept_ds in

          let phase =
            if RC.empty research || research_ds <> [] then Research
            else if concept = None then Design
            else Built
          in
          ( research_ds @ concept_ds,
            {
              path = p.path;
              dir = p.dir;
              research;
              research_findings = List.length research_ds;
              concept;
              starter = false;
              in_site = root <> None;
              stores_only;
              phase;
            } )
        in
        let phase = if starter && brief.phase = Built then Implementation else brief.phase in
        (ds, { brief with starter; phase }))
      pages
  in
  let findings = List.map fst results in
  (Stage.get unique "" findings (fun () -> List.concat_map once findings), List.map snd results)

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

let%test "the page brief uses each full product ID and the same kind as its builder" =
  Lfm_testkit.with_temp_dir "lfm-products" @@ fun dir ->
  let config =
    Result.get_ok
      (Lfm_site.Config.parse ~file:"lfm.json"
         {|{"deliverables":{"book-direct":{"sell":"page"},"deck-shop":{"sell":"shops"},"deck":{"sell":"page"},"unknown":{"sell":"shops"}}}|})
  in
  let add id = Fs.mkdir_p (Filename.concat dir ("deliverables/" ^ id)) in
  let optional () = stores_only ~config (products dir) in
  List.iter add [ ".private"; "_draft" ];
  Fs.write_atomic (Filename.concat dir "deliverables/readme") "notes";
  (not (optional ()))
  && (add "book-first";
      optional ())
  && (add "paper-notes";
      optional ())
  && (add "deck-shop";
      optional ())
  && List.sort compare (deliverables (products dir)) = [ "deck-shop"; "paper-notes" ]
  && (add "deck";
      not (optional ()))
  && List.for_all
       (fun id -> not (stores_only ~config [ (id, Lfm_deliver.Kind.of_id id) ]))
       [ "unknown"; "book-direct"; "book-"; "paper-bad--id" ]

let%test "bare and named books and papers agree on when a sales page is optional" =
  let optional text id =
    let config = Result.get_ok (Lfm_site.Config.parse ~file:"lfm.json" text) in
    stores_only ~config [ (id, Lfm_deliver.Kind.of_id id) ]
  in
  List.for_all (optional "{}") [ "book"; "book-long"; "paper"; "paper-free" ]
  && (not (optional {|{"deliverables":{"book":{"sell":"page"}}}|} "book"))
  && not (optional "{}" "document-free")
