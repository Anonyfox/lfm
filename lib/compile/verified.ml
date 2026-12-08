(* Pages verified: each page's shipped bytes read as a browser reads them (the oracle), styled by Blitz,
   and checked by the rule catalogue. The result of a page is kept in memory (Memo) under a key of
   everything it was computed from; what it read that is not named by its content is recorded with
   it and compared again before it is reused. *)
open Lfm_base
module Html = Lfm_html.Html

type dep = Asset of string | Shipped of string

type t = {
  bytes : string;
  repairs : Diagnostic.t list;
  compaction : Diagnostic.t list;
  findings : Diagnostic.t list;
  summary : Lfm_check.Site.summary;
  style_error : Diagnostic.t list;
  deps : (dep * Digest.t) list;
  hinted : int;
}

type run = { pages : (string * t) list; engine : Diagnostic.t list }

let memo : t Memo.t = Memo.create ()

let forget ~scope =
  Memo.advance memo ~scope;
  Memo.advance memo ~scope

let digest v = Digest.string (Marshal.to_string v [])

let fingerprint ~asset ~shipped = function
  | Asset url -> digest (asset url : string option)
  | Shipped url -> digest (shipped url : Lfm_check.Page.shipped option)

let valid ~asset ~shipped v =
  List.for_all (fun (d, fp) -> Digest.equal (fingerprint ~asset ~shipped d) fp) v.deps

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

let run ~par ~scope ~base ~files ~asset ~shipped ~page ~served misses =
  if misses = [] then { pages = []; engine = [] }
  else
    let repairs, reads, compaction = read ~par (List.map snd misses) in
    let styles, engine =
      Prof.stage "styles" @@ fun () ->
      match
        Lfm_native.Style.compute ~par ~files ~props:Lfm_check.Styles.names
          (List.filter_map
             (fun (r : Oracle.read) ->
               Option.map
                 (fun url ->
                   (* A stylesheet split for the first screen counts as loaded: the checks read
                      the page as visitors see it once it has arrived. *)
                   let html =
                     if not (Lfm_base.Text.contains r.page.bytes "this.media=") then r.page.bytes
                     else
                       let t = Critical_css.loaded r.page.tree in
                       if List.exists (located r.page.file) compaction then Html.to_string t
                       else Html.compact t
                   in
                   (r.page.file, { Lfm_native.Style.html; base = url }))
                 (served r.page.file))
             reads)
      with
      | Ok docs -> (docs, [])
      | Error e ->
          ( [],
            [
              Rule.report Compile_rules.engine ("The style engine failed: " ^ e)
                ~fix:"Report this to lfm.";
            ] )
    in
    (* Files named by their content need no record: the page's bytes name them. *)
    let assets_url = base ^ "/" ^ Output.assets ^ "/" in
    let checked =
      Prof.stage "check" @@ fun () ->
      Lfm_par.map par
        (fun (r : Oracle.read) ->
          let file = r.page.file in
          let deps = ref [] in
          let record dep url v =
            if not (String.starts_with ~prefix:assets_url url) then deps := (dep, digest v) :: !deps;
            v
          in
          let asset' url = record (Asset url) url (asset url)
          and shipped' url = record (Shipped url) url (shipped url) in
          let style, style_error =
            match List.assoc_opt file styles with
            | Some (Ok d) -> (Some d, [])
            | Some (Error e) ->
                ( None,
                  [
                    Rule.at Compile_rules.engine file ("The style engine failed: " ^ e)
                      ~fix:
                        "Report this to lfm with the page; the rules that read styles did not run.";
                  ] )
            | None -> (None, [])
          in
          (* Loading hints from where the images render, written before the checks read the
             page, so they check what ships. *)
          let hints =
            match style with
            | Some _ ->
                Hints.decide (Lfm_check.Ctx.make (page r style ~asset:asset' ~shipped:shipped'))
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
            Lfm_check.Catalogue.run_page (page r style ~asset:asset' ~shipped:shipped')
          in
          ( r,
            style,
            {
              hinted = Hints.count hints;
              bytes = r.page.bytes;
              repairs = List.filter (located file) repairs;
              compaction = List.filter (located file) compaction;
              findings;
              summary;
              style_error;
              deps = List.sort_uniq compare !deps;
            } ))
        reads
    in
    let pages =
      List.map2
        (fun (key, _) ((r : Oracle.read), style, v) ->
          (* Only a complete answer is kept: the parser and the style engine both answered. *)
          if r.at <> None && style <> None then Memo.add memo ~scope key v;
          (key, v))
        misses checked
    in
    {
      pages;
      engine =
        engine @ List.filter (fun (d : Diagnostic.t) -> d.location = None) (repairs @ compaction);
    }

(* ── The stage: every page a compile ships ── *)

type page = {
  file : string;
  url : string option;
  tree : Html.node list;
  bytes : string;
  inputs : string;
}

let pages ?(par = Lfm_par.sequential) ~scope ~today ~served ~page ins =
  let base = Served.base served in
  let asset = Served.asset served and shipped = Served.shipped served in
  let files = Served.styles served in
  (* Files under _assets/ are named by their content, so a page's bytes pin them; any other file a
     stylesheet can load (a public font) joins every key. *)
  let loose =
    let assets_url = base ^ "/" ^ Output.assets ^ "/" in
    Digest.string
      (String.concat "\000"
         (List.concat_map
            (fun (f : Lfm_native.Style.file) ->
              if String.starts_with ~prefix:assets_url f.url then []
              else [ f.url; Digest.string f.data ])
            files))
  in
  let key p =
    Digest.to_hex
      (Digest.string
         (String.concat "\000"
            [
              p.file;
              Option.value ~default:"" p.url;
              p.inputs;
              today;
              loose;
              Marshal.to_string p.tree [];
            ]))
  in
  let keyed = Prof.stage "keys" (fun () -> Lfm_par.map par (fun p -> (p, key p)) ins) in
  let known =
    List.map (fun (p, k) -> (p, k, Memo.find memo ~scope k ~valid:(valid ~asset ~shipped))) keyed
  in
  let urls = Hashtbl.create 64 in
  List.iter (fun p -> Option.iter (Hashtbl.replace urls p.file) p.url) ins;
  let fresh =
    Prof.stage "verify" (fun () ->
        run ~par ~scope ~base ~files ~asset ~shipped ~page ~served:(Hashtbl.find_opt urls)
          (List.filter_map
             (fun (p, k, v) ->
               match v with
               | Some _ -> None
               | None -> Some (k, { Oracle.file = p.file; tree = p.tree; bytes = p.bytes }))
             known))
  in
  Memo.advance memo ~scope;
  (* [run] answers every page it was given, by its key. *)
  let by_key = Hashtbl.create 64 in
  List.iter (fun (k, v) -> Hashtbl.replace by_key k v) fresh.pages;
  ( List.map (fun (p, k, v) -> (p, match v with Some v -> v | None -> Hashtbl.find by_key k)) known,
    List.length fresh.pages,
    fresh.engine )
