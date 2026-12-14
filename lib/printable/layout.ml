module S = Lfm_native.Style
module Dom = Lfm_check.Dom
open Lfm_base

let origin = "https://printable.lfm/"

type laid = {
  edition : Build.edition;
  doc : S.doc;
  dom : Dom.t;
  sections : int array;
  page : Lfm_check.Page.t;
}

(* ── Files ── *)

let skipped rel =
  rel = Build.file || rel = "listing.md"
  || String.starts_with ~prefix:"data/" rel
  || Filename.check_suffix rel ".html"

let files ~dir ~components =
  let under root prefix keep =
    List.filter_map
      (fun rel ->
        if not (keep rel) then None
        else
          let path = Filename.concat root rel in
          Option.map (fun data -> ({ S.url = origin ^ prefix ^ rel; data }, path)) (Fs.read path))
      (Fs.files_under root)
  in
  under dir "" (fun rel -> not (skipped rel))
  @ List.concat_map
      (fun (c : Lfm_tmpl.Component.t) ->
        under (Filename.dirname c.file)
          ("_shared/" ^ c.name ^ "/")
          (fun rel -> not (Filename.check_suffix rel ".html")))
      components

(* ── Layout ── *)

(* What the browser builds from an edition's bytes, each element with where it was written: implied
   elements (a table's tbody) take their parent's place; markup the parser repairs is a finding. *)
let browser_tree ~file (e : Build.edition) html =
  match
    Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = html; charset = Some "utf-8" }) ]
  with
  | Error why | Ok [ (_, Error why) ] -> Error why
  | Ok [ (_, Ok d) ] ->
      let rec count acc = function
        | [] -> acc
        | Html.Element { children; _ } :: rest -> count (count (acc + 1) children) rest
        | Html.Origin (_, kids) :: rest -> count (count acc kids) rest
        | _ :: rest -> count acc rest
      in
      let ats = Array.make (count 0 d.nodes) Html.nowhere in
      let repair =
        Lfm_html.Repair.align ~matched:(fun i a -> ats.(i) <- a) ~ours:e.document ~browser:d.nodes
      in
      let found =
        match repair with
        | None -> []
        | Some r ->
            let what, fix = Lfm_html.Repair.message r in
            [ Rule.at Printable_rules.markup file what ~fix ]
      in
      let dom = Dom.build ~at:(Array.get ats) d.nodes in
      Ok (dom, d.nodes, Array.get ats, found)
  | Ok _ -> Error "the HTML parser answered another number of documents"

let lay_out ?(par = Lfm_par.sequential) ?look ?copy ~file ~files editions =
  (* What each file says it is, read once for every edition: images.generated judges it. *)
  let made =
    let t = Hashtbl.create 16 in
    List.iter
      (fun ((f : S.file), _) -> Hashtbl.replace t f.url (Lfm_native.Provenance.of_string f.data))
      files;
    fun u -> Option.value ~default:Lfm_native.Provenance.Unknown (Hashtbl.find_opt t u)
  in
  (* Editions of one paper lay out together; each paper is one call. *)
  let by_paper =
    List.fold_left
      (fun acc (e : Build.edition) ->
        let k = e.edition.paper.key in
        match List.assoc_opt k acc with
        | Some l -> (k, e :: l) :: List.remove_assoc k acc
        | None -> (k, [ e ]) :: acc)
      [] editions
  in
  let laid =
    List.concat_map
      (fun (_, es) ->
        let es = List.rev es in
        let p = (List.hd es).Build.edition.paper in
        let size =
          ( int_of_float (Float.ceil (p.width *. Paper_checks.px_per_mm)),
            int_of_float (Float.ceil (p.height *. Paper_checks.px_per_mm)) )
        in
        let docs = List.map (fun (e : Build.edition) -> (e, Html.to_string e.document)) es in
        match
          S.compute ~par ~files:(List.map fst files) ~print:size ~props:Paper_checks.props
            (List.map (fun (e, html) -> ((e, html), { S.html; base = origin; sheets = [] })) docs)
        with
        | Error e -> [ Error e ]
        | Ok styled ->
            List.map
              (fun (((e : Build.edition), html), r) ->
                Result.bind r (fun doc ->
                    Result.bind (browser_tree ~file e html) (fun (dom, nodes, at, found) ->
                        let n = Dom.length dom in
                        let aligned =
                          n = S.elements doc
                          && List.for_all
                               (fun i -> Dom.name dom i = S.name doc i)
                               (List.init n Fun.id)
                        in
                        if not aligned then
                          Error "the style engine and the HTML parser built different trees"
                        else
                          let body =
                            List.find_opt (fun i -> Dom.name dom i = "body") (List.init n Fun.id)
                          in
                          let sections =
                            match body with
                            | None -> []
                            | Some body ->
                                List.filter
                                  (fun i -> Dom.parent dom i = body && Dom.name dom i = "section")
                                  (List.init n Fun.id)
                          in
                          let sections = Array.of_list sections in
                          let paper =
                            {
                              Lfm_check.Page.label = e.edition.label;
                              digital = e.edition.paper.digital;
                              sections;
                              files = List.map (fun ((f : S.file), path) -> (f.url, path)) files;
                              pictures =
                                (match look with
                                | Some { Build.art = Some a; _ } -> a <> Build.No_art
                                | _ -> false);
                            }
                          in
                          let concept =
                            Option.map
                              (fun (lk : Build.look) ->
                                {
                                  Lfm_check.Page.colors = lk.colors;
                                  families = lk.families;
                                  imagery = 0;
                                  (* The plan's Art line: generated art is planned art. *)
                                  images =
                                    (match lk.art with
                                    | Some Build.Generated -> [ ("", Image_kind.Generated) ]
                                    | _ -> []);
                                  use = [];
                                  avoid = [];
                                  spine = [];
                                })
                              look
                          in
                          let page =
                            Lfm_check.Page.v ~at ~styles:doc ~served:origin ?concept ?copy ~paper
                              ~made
                              ~asset:(fun u ->
                                List.find_map
                                  (fun ((f : S.file), _) -> if f.url = u then Some f.data else None)
                                  files)
                              ~file ~bytes:html nodes
                          in
                          Ok ({ edition = e; doc; dom; sections; page }, found))))
              styled)
      (List.rev by_paper)
  in
  match List.find_map (function Error e -> Some e | Ok _ -> None) laid with
  | Some e -> Error e
  | None ->
      let laid = List.filter_map Result.to_option laid in
      Ok (List.map fst laid, List.concat_map snd laid)
