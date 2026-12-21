(* Pages verified: each page's shipped bytes read as a browser reads them (the oracle), styled by Blitz,
   and checked by the rule catalogue. The result of a page is kept in memory (Memo) under a key of
   everything it was computed from; what it read that is not named by its content is recorded with
   it and compared again before it is reused. *)
open Lfm_base
module Html = Lfm_html.Html

type dep =
  | Asset of string * Digest.t
  | Shipped of string * Lfm_check.Page.shipped option
  | Made of string * Lfm_native.Provenance.t

type t = {
  bytes : string;
  repairs : Diagnostic.t list;
  compaction : Diagnostic.t list;
  findings : Diagnostic.t list;
  summary : Lfm_check.Site.summary;
  style_error : Diagnostic.t list;
  reads : string list;  (** The local URLs requested by scripts. *)
  deps : dep list;
  hinted : int;
  sized : int;
  critical : bool;
}

type run = { pages : (string * t) list; engine : Diagnostic.t list }

type page = {
  path : string;  (** Page path in discovery. *)
  file : string;
  url : string option;
  tree : Html.node list;
  bytes : string;
  inputs : string * Lfm_check.Page.concept option;
}

let memo = Stage.create ()

(* The file in each cache folder that holds the page's entry in [memo], kept as the entry is: a page
   answered from memory still names its file, so a sweep keeps it. *)
let names : (string * string, string) Hashtbl.t = Hashtbl.create 64
let names_guard = Mutex.create ()

let on_disk c file name =
  Mutex.protect names_guard (fun () ->
      match name with
      | Some n -> Hashtbl.replace names (Cache_dir.dir c, file) n
      | None -> Hashtbl.remove names (Cache_dir.dir c, file))

let named c file =
  Mutex.protect names_guard (fun () -> Hashtbl.find_opt names (Cache_dir.dir c, file))

let digest v = Digest.string (Marshal.to_string v [])

(* Keep small answers as values. Only an unbounded body needs a digest. *)
let valid ~asset ~shipped ~made v =
  List.for_all
    (function
      | Asset (url, fp) -> Digest.equal fp (digest (asset url : string option))
      | Shipped (url, was) -> shipped url = was
      | Made (url, was) -> made url = was)
    v.deps

let located file (d : Diagnostic.t) =
  match d.location with Some l -> l.file = file | None -> false

(* The oracle over the pages; a page the browser reads differently is read again plain: if that reads
   right, compaction was at fault (an lfm bug) and the page ships plain. Rare, so tried only then. *)
let read ~par (pages : Oracle.page list) =
  let repairs, reads = Prof.stage "oracle" (fun () -> Oracle.check ~par pages) in
  let suspects =
    List.filter (fun (p : Oracle.page) -> List.exists (located p.file) repairs) pages
  in
  if suspects = [] then (repairs, reads, [])
  else
    let plain =
      List.map (fun (p : Oracle.page) -> { p with bytes = Html.to_string p.tree }) suspects
    in
    let plain_repairs, plain_reads = Oracle.check ~par plain in
    let fine =
      List.filter_map
        (fun (r : Oracle.read) ->
          if List.exists (located r.page.file) plain_repairs then None else Some (r.page.file, r))
        plain_reads
    in
    let fixed file = List.assoc_opt file fine in
    ( List.filter
        (fun (d : Diagnostic.t) ->
          match d.location with Some l -> fixed l.file = None | None -> true)
        repairs,
      List.map (fun (r : Oracle.read) -> Option.value ~default:r (fixed r.page.file)) reads,
      List.map
        (fun (file, _) ->
          Rule.at Compile_rules.compaction file
            "The compact form of this page would be read differently, so it ships uncompacted."
            ~fix:"Report this page to lfm: compaction must never change a page.")
        fine )

let run ~checkpoint ~stale ~finished ~par ~interact ~base ~files ~paths ~sizes ~asset ~shipped ~made
    ~page ~served misses =
  if misses = [] then { pages = []; engine = [] }
  else
    let repairs, reads, compaction = read ~par (List.map snd misses) in
    checkpoint ();
    (* The stylesheets each page blocks on: the style model splits them for its first screen. *)
    let local =
      let t = Hashtbl.create 16 in
      List.iter (fun (f : Lfm_native.Style.file) -> Hashtbl.replace t f.url ()) files;
      fun url ->
        Hashtbl.mem t url && Filename.check_suffix (List.hd (String.split_on_char '?' url)) ".css"
    in
    let inputs =
      List.filter_map
        (fun (r : Oracle.read) ->
          Option.bind (served r.page.file) (fun url ->
              Result.to_option (Href.parse url)
              |> Option.map (fun base ->
                  let sheets = Critical_css.blocking ~base ~local r.page.tree in
                  (r.page.file, (base, { Lfm_native.Style.html = r.page.bytes; base = url; sheets })))))
        reads
    in
    let styles, engine =
      Prof.stage "styles" @@ fun () ->
      match
        Lfm_native.Style.compute ~par ~interact ~files ~paths ~sizes
          ~props:(Lfm_check.Styles.names @ Sizes.props)
          (List.map (fun (file, (_, input)) -> (file, input)) inputs)
      with
      | Ok docs -> (docs, [])
      | Error e ->
          ( [],
            [
              Rule.report Compile_rules.engine ("The style engine failed: " ^ e)
                ~fix:"Report this to lfm.";
            ] )
    in
    checkpoint ();
    (* Files named by their content need no record: the page's bytes name them. What else a page's
       repairs and checks read is recorded with its result. *)
    let assets_url = base ^ "/" ^ Output.assets ^ "/" in
    let deps = List.map (fun (r : Oracle.read) -> (r.page.file, ref [])) reads in
    let recorder file =
      let deps = List.assoc file deps in
      let record dep = deps := dep :: !deps in
      ( (fun url ->
          let body = asset url in
          if not (String.starts_with ~prefix:assets_url url) then record (Asset (url, digest body));
          body),
        (fun url ->
          let v = shipped url in
          record (Shipped (url, v));
          v),
        fun url ->
          let v = made url in
          record (Made (url, v));
          v )
    in
    (* Image dimensions ({!Sizes}): decided from the page as styled, written, and the page styled
       again, so the load the metrics simulate is the one that ships. The layout is the same; a
       page the engine fails on the second time ships as it was. *)
    let reads, styles, sized =
      Prof.stage "sizes" @@ fun () ->
      let decided =
        Lfm_par.map par
          (fun (r : Oracle.read) ->
            match List.assoc_opt r.page.file styles with
            | Some (Ok d) when Sizes.unsized r.browser ->
                let asset', shipped', made' = recorder r.page.file in
                let t =
                  Sizes.decide ~held:(Html.held "img" r.page.tree) ~shipped:shipped'
                    (Lfm_check.Ctx.make
                       (page r (Some d) ~asset:asset' ~shipped:shipped' ~made:made'))
                in
                if t = Sizes.none then None
                else
                  let tree = Sizes.apply t r.page.tree in
                  let plain = List.exists (located r.page.file) compaction in
                  Some
                    ( r.page.file,
                      ( {
                          r with
                          page =
                            {
                              r.page with
                              tree;
                              bytes = (if plain then Html.to_string tree else Html.compact tree);
                            };
                          browser = Sizes.apply t r.browser;
                        },
                        t ) )
            | _ -> None)
          reads
        |> List.filter_map Fun.id
      in
      if decided = [] then (reads, styles, [])
      else
        let again =
          match
            Lfm_native.Style.compute ~par ~interact ~files ~paths ~sizes
              ~props:(Lfm_check.Styles.names @ Sizes.props)
              (List.filter_map
                 (fun (file, ((r : Oracle.read), _)) ->
                   Option.map
                     (fun (_, (input : Lfm_native.Style.input)) ->
                       (file, { input with html = r.page.bytes }))
                     (List.assoc_opt file inputs))
                 decided)
          with
          | Ok docs -> List.filter_map (function f, Ok d -> Some (f, d) | _, Error _ -> None) docs
          | Error _ -> []
        in
        let done_ file =
          match (List.assoc_opt file decided, List.assoc_opt file again) with
          | Some (r, t), Some d -> Some (r, t, d)
          | _ -> None
        in
        ( List.map
            (fun (r : Oracle.read) ->
              match done_ r.page.file with Some (r, _, _) -> r | None -> r)
            reads,
          List.map
            (fun (file, s) ->
              match done_ file with Some (_, _, d) -> (file, Ok d) | None -> (file, s))
            styles,
          List.filter_map
            (fun (file, _) -> Option.map (fun (_, t, _) -> (file, t)) (done_ file))
            decided )
    in
    (* Critical CSS: each split page rewritten, read again as a browser reads it, and its model
       realigned with the elements the rewrite inserted; a page the browser reads otherwise than
       planned keeps its stylesheet blocking (an lfm bug, reported). *)
    let reads, styles, critical, unsplit =
      Prof.stage "critical css" @@ fun () ->
      let split =
        List.filter_map
          (fun (r : Oracle.read) ->
            match (List.assoc_opt r.page.file styles, List.assoc_opt r.page.file inputs) with
            | Some (Ok d), Some (base, input) -> (
                match Lfm_native.Style.critical d with
                | Some (Split css) ->
                    let tree = Critical_css.rewrite ~base ~sheets:input.sheets css r.page.tree in
                    let plain = List.exists (located r.page.file) compaction in
                    Some
                      ( (r, d, base, input.sheets),
                        {
                          Oracle.file = r.page.file;
                          tree;
                          bytes = (if plain then Html.to_string tree else Html.compact tree);
                        } )
                | _ -> None)
            | _ -> None)
          reads
      in
      if split = [] then (reads, styles, [], [])
      else
        let repaired, again = Oracle.check ~par (List.map snd split) in
        let done_ =
          List.filter_map
            (fun (((r : Oracle.read), d, base, sheets), (a : Oracle.read)) ->
              if List.exists (located a.page.file) repaired then None
              else
                Option.map
                  (fun (from, names) -> (r.page.file, (a, Lfm_native.Style.realign d ~from ~names)))
                  (Critical_css.align ~base ~sheets ~before:r.browser ~after:a.browser))
            (List.combine (List.map fst split) again)
        in
        ( List.map
            (fun (r : Oracle.read) ->
              match List.assoc_opt r.page.file done_ with Some (a, _) -> a | None -> r)
            reads,
          List.map
            (fun (file, s) ->
              match List.assoc_opt file done_ with Some (_, d) -> (file, Ok d) | None -> (file, s))
            styles,
          List.map fst done_,
          List.filter_map
            (fun (((r : Oracle.read), _, _, _), _) ->
              if List.mem_assoc r.page.file done_ then None else Some r.page.file)
            split )
    in
    checkpoint ();
    let left = Atomic.make (List.length reads) in
    let checked =
      Prof.stage "check" @@ fun () ->
      Lfm_par.map par
        (fun (r : Oracle.read) ->
          let file = r.page.file in
          if stale file then None
          else
            let deps = List.assoc file deps in
            let asset', shipped', made' = recorder file in
            let style, style_error =
              match List.assoc_opt file styles with
              | Some (Ok d) -> (Some d, Compile_rules.metrics_failed file d)
              | Some (Error e) ->
                  ( None,
                    [
                      Rule.at Compile_rules.engine file ("The style engine failed: " ^ e)
                        ~fix:
                          "Report this to lfm with the page; the rules that read styles did not \
                           run.";
                    ] )
              | None -> (None, [])
            in
            (* What the page's scripts read, found or not, is what its result depends on. *)
            let reads =
              match Option.bind style Lfm_native.Style.script with
              | None -> []
              | Some script ->
                  let prefix = base ^ "/" in
                  List.filter_map
                    (fun url ->
                      ignore (asset' url);
                      if String.starts_with ~prefix url then
                        Some
                          (String.sub url (String.length prefix)
                             (String.length url - String.length prefix))
                      else None)
                    script.reads
            in
            (* Loading hints from where the images render, written before the checks read the
             page, so they check what ships. *)
            let hints =
              match style with
              | Some _ ->
                  Hints.decide ~held:(Html.held "img" r.page.tree)
                    (Lfm_check.Ctx.make (page r style ~asset:asset' ~shipped:shipped' ~made:made'))
              | None -> Hints.none
            in
            let r =
              if hints = Hints.none then r
              else
                let tree = Hints.apply hints r.page.tree in
                let plain = List.exists (located file) compaction in
                {
                  r with
                  page =
                    {
                      r.page with
                      tree;
                      bytes = (if plain then Html.to_string tree else Html.compact tree);
                    };
                  browser = Hints.apply hints r.browser;
                }
            in
            let findings, summary =
              Lfm_check.Catalogue.run_page
                (page r style ~asset:asset' ~shipped:shipped' ~made:made')
            in
            let findings =
              match Option.bind style Lfm_native.Style.critical with
              | Some c -> Critical_css.findings ~file c @ findings
              | None -> findings
            in
            let findings =
              if not (List.mem file unsplit) then findings
              else
                Rule.at Compile_rules.engine file
                  "The page with its critical CSS inline would be read differently than planned, \
                   so its stylesheet keeps blocking."
                  ~fix:"Report this page to lfm: the critical CSS rewrite must never change a page."
                :: findings
            in
            let remaining = Atomic.fetch_and_add left (-1) - 1 in
            Option.iter Prof.document style;
            Stage.depend "verified" [ file ];
            finished file;
            Stage.early (List.filter (located file) repairs @ style_error @ findings) remaining;
            Some
              ( r,
                style,
                {
                  hinted = Hints.count hints;
                  sized = Option.fold ~none:0 ~some:Sizes.count (List.assoc_opt file sized);
                  critical = List.mem file critical;
                  bytes = r.page.bytes;
                  repairs = List.filter (located file) repairs;
                  compaction = List.filter (located file) compaction;
                  findings;
                  summary;
                  style_error;
                  reads;
                  deps = List.sort_uniq compare !deps;
                } ))
        reads
    in
    let pages =
      List.filter_map
        (function
          | _, None -> None
          | (key, _), Some ((r : Oracle.read), style, v) ->
              (* A per-page error is a completed answer, but has no script read set. In that
             case keep all the engine inputs. Never keep a batch failure. *)
              let file = r.page.file in
              (if r.at <> None && List.mem_assoc file styles then
                 let guard = if Option.is_some style then None else Some (files, paths, sizes) in
                 ignore (Stage.compute memo file key (fun () -> (v, guard))));
              Some (file, v))
        (List.combine misses checked)
    in
    {
      pages;
      engine =
        engine @ List.filter (fun (d : Diagnostic.t) -> d.location = None) (repairs @ compaction);
    }

(* ── The stage: every page a compile ships ── *)

let pages ?(prior = []) ?schedule ?cache ?(par = Lfm_par.sequential) ?(interact = fun _ -> true)
    ~served ~page ins =
  let base = Served.base served in
  let asset = Served.asset served and shipped = Served.shipped served in
  let made = Served.made served in
  let files = Served.styles served
  and paths = Served.paths served
  and sizes = Served.sizes served in
  (* Files under _assets/ are named by their content, so a page's bytes pin them; any other file a
     stylesheet can load (a public font) joins every key. What scripts read is recorded per page
     (below), so a script or data file joins only the keys of the pages that read it. *)
  let loose =
    let assets_url = base ^ "/" ^ Output.assets ^ "/" in
    Digest.string
      (String.concat "\000"
         (List.concat_map
            (fun (f : Lfm_native.Style.file) ->
              if String.starts_with ~prefix:assets_url f.url || Ext.scripted f.url then []
              else [ f.url; Digest.string f.data ])
            files))
  in
  let valid_value (v, guard) =
    valid ~asset ~shipped ~made v
    && Option.fold ~none:true ~some:(fun inputs -> compare inputs (files, paths, sizes) = 0) guard
  in
  (* A page this process has not verified is looked up on disk, where a compile before it left its
     result with every read it made ({!Stage.export}): a new process verifies only what changed. A
     memory hit names the file its entry came from or went to ({!on_disk}), so lfm dev keeps the
     folder to the site's pages too. *)
  let disk p k =
    Option.bind cache (fun c ->
        Option.bind (Stage.disk_key p.file k) (fun key ->
            let name = Cache_dir.name c key in
            Cache_dir.use c name;
            let v =
              Option.bind
                (Fs.observing_with None (fun () -> Cache_dir.load c name))
                (Stage.import ~valid_value memo p.file k)
            in
            if v <> None then on_disk c p.file (Some name);
            v))
  in
  let known =
    Prof.stage "keys" (fun () ->
        Lfm_par.map par
          (fun p ->
            let k = (loose, p) in
            let v =
              match Stage.find ~valid_value memo p.file k with
              | Some v ->
                  Option.iter
                    (fun c ->
                      match named c p.file with
                      | Some name -> Cache_dir.use c name
                      | None -> Cache_dir.unnamed c)
                    cache;
                  Some v
              | None -> disk p k
            in
            (p, k, Option.map fst v))
          ins)
  in
  let urls = Hashtbl.create 64 in
  List.iter (fun p -> Option.iter (Hashtbl.replace urls p.file) p.url) ins;
  let misses =
    List.filter_map
      (fun (p, k, v) ->
        match v with
        | Some _ -> None
        | None -> Some (k, { Oracle.file = p.file; tree = p.tree; bytes = p.bytes }))
      known
  in
  let names = Hashtbl.create 128 in
  List.iter (fun p -> Hashtbl.replace names p.file p.path) ins;
  let finished file =
    Option.iter (fun t -> Schedule.finished t (Hashtbl.find names file)) schedule
  in
  let stale file =
    Option.fold ~none:false ~some:(fun t -> Schedule.stale t (Hashtbl.find names file)) schedule
  in
  let batch ~checkpoint =
    run ~checkpoint ~stale ~finished ~par ~interact ~base ~files ~paths ~sizes ~asset ~shipped ~made
      ~page ~served:(Hashtbl.find_opt urls)
  in
  let fresh =
    Prof.stage "verify" (fun () ->
        match schedule with
        | None -> batch ~checkpoint:ignore misses
        | Some t ->
            List.iter (fun p -> Schedule.page t p.path p.bytes) ins;
            let first = ref true in
            let verify ~checkpoint xs =
              if !first then (
                first := false;
                List.iter (fun ds -> Stage.early ds (List.length misses)) prior);
              batch ~checkpoint xs
            in
            let groups = Schedule.batches t ~path:(fun ((_, p), _) -> p.path) verify misses in
            {
              pages = List.concat_map (fun g -> g.pages) groups;
              engine = List.concat_map (fun g -> g.engine) groups;
            })
  in
  Prof.count "pages verified" (List.length fresh.pages);
  Option.iter
    (fun c ->
      Prof.stage "kept" @@ fun () ->
      Lfm_par.map ~light:true par
        (fun ((k, (p : Oracle.page)) : _ * Oracle.page) ->
          match (Stage.export memo p.file k, Stage.disk_key p.file k) with
          | Some bytes, Some key ->
              let name = Cache_dir.name c key in
              Cache_dir.use c name;
              Fs.observing_with None (fun () -> Cache_dir.store c name bytes);
              on_disk c p.file (Some name)
          | _ -> on_disk c p.file None)
        misses
      |> ignore)
    cache;
  (* [run] answers every page it was given, by its key. *)
  let by_key = Hashtbl.create 64 in
  List.iter (fun (k, v) -> Hashtbl.replace by_key k v) fresh.pages;
  ( List.map
      (fun (p, _, v) -> (p, match v with Some v -> v | None -> Hashtbl.find by_key p.file))
      known,
    List.length fresh.pages,
    fresh.engine )
