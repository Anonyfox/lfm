(* The render stage (section 6): the site's components parsed and their inputs inferred, then every
   page rendered with its config, its site and the components, in parallel. What each page read and
   called is kept for the schema (keys nothing reads) and for template.unused. *)
open Lfm_base
open Lfm_site

type page = {
  page : Discover.page;
  value : Lfm_tmpl.Value.t;
  result : (Lfm_html.Html.node list * string list, Diagnostic.t list) result;
  warnings : Diagnostic.t list;
  fields : string list;
  calls : string list option;
}

type t = { pages : page list; fields : string list; unused : Diagnostic.t list }

let none = { pages = []; fields = []; unused = [] }

let components root names =
  List.fold_left
    (fun (acc, errs) name ->
      let dir = Filename.concat (Filename.concat root "_shared") name in
      let file = Filename.concat dir (name ^ ".html") in
      match Lfm_tmpl.Check.component_name name with
      | Error (what, fix) -> (acc, Rule.at Compile_rules.component_name dir what ~fix :: errs)
      | Ok () -> (
          match Fs.read file with
          | None ->
              ( acc,
                Rule.at Compile_rules.component_missing file
                  (Printf.sprintf "_shared/%s/ has no %s.html." name name)
                  ~fix:(Printf.sprintf "Add %s.html, or remove the folder." name)
                :: errs )
          | Some src -> (
              match Result.bind (Lfm_tmpl.Parser.parse ~file src) Lfm_tmpl.Structure.build with
              | Error d -> (acc, d :: errs)
              | Ok nodes -> (
                  match Lfm_tmpl.Check.infer ~name ~file nodes with
                  | Ok c -> (c :: acc, errs)
                  | Error ds -> (acc, List.rev_append ds errs)))))
    ([], []) names

(* ── Rendering one page: the fields it reads, the components it used, its tree or findings ── *)

let render_page ~site ~site_shape ~comps ((p : Discover.page), page_v) =
  let warnings = ref [] in
  let used = ref [] and fields = ref [] and calls = ref None and empty = ref [] in
  let file = Filename.concat p.dir "page.html" in
  let result =
    match Fs.read file with
    | None ->
        Error
          [
            (if Sys.file_exists file then
               Rule.at Compile_rules.page_missing file "page.html cannot be read."
                 ~fix:"Check the file's permissions."
             else
               Rule.at Compile_rules.page_missing file "The page has no page.html."
                 ~fix:"Add page.html, the page's template.");
          ]
    | Some src -> (
        match Result.bind (Lfm_tmpl.Parser.parse ~file src) Lfm_tmpl.Structure.build with
        | Error d -> Error [ d ]
        | Ok nodes -> (
            fields := Lfm_tmpl.Check.fields nodes;
            calls := Some (Lfm_tmpl.Check.calls nodes);
            match
              Lfm_tmpl.Check.page ~file ~page:page_v ~site:site_shape ~components:comps nodes
            with
            | _ :: _ as ds -> Error ds
            | [] -> (
                let env =
                  Lfm_tmpl.Render.make_env
                    ~globals:[ ("page", page_v); ("site", site) ]
                    ~site ~components:comps
                    ~record:(fun n -> if not (List.mem n !used) then used := n :: !used)
                    ~warn:(fun d -> empty := d :: !empty)
                    ()
                in
                match Lfm_tmpl.Render.render env ~file nodes with
                | Ok html -> (
                    (* Structured data from config, into the head (5.7). *)
                    match Jsonld.place env ~file:(Filename.concat p.dir "lfm.json") page_v html with
                    | Ok (html, w) ->
                        (* A component rendered many times warns as often: each once. *)
                        warnings := w @ List.sort_uniq compare !empty;
                        Ok (html, !used)
                    | Error ds -> Error ds)
                | Error d -> Error [ d ])))
  in
  { page = p; value = page_v; result; warnings = !warnings; fields = !fields; calls = !calls }

(* template.unused: when the whole site rendered and every page parsed, a component no page and no
   component calls, in any branch. *)
let unused ~comps pages =
  if pages = [] || List.exists (fun (p : page) -> p.calls = None) pages then []
  else
    let called = Hashtbl.create 32 in
    List.iter
      (fun (p : page) -> Option.iter (List.iter (fun n -> Hashtbl.replace called n ())) p.calls)
      pages;
    List.iter
      (fun (c : Lfm_tmpl.Component.t) ->
        List.iter
          (fun n -> if n <> c.name then Hashtbl.replace called n ())
          (Lfm_tmpl.Check.calls c.nodes))
      comps;
    List.filter_map
      (fun (c : Lfm_tmpl.Component.t) ->
        if Hashtbl.mem called c.name then None
        else
          Some
            (Rule.at Lfm_tmpl.Tmpl_rules.unused c.file
               (Printf.sprintf "No page or component calls %s." c.name)
               ~fix:
                 (Printf.sprintf "Call %s(…) where it belongs, or delete _shared/%s/." c.name c.name)))
      comps

let run ?(par = Lfm_par.sequential) ~site ~site_shape ~comps ~whole pages =
  let pages = Lfm_par.map par (render_page ~site ~site_shape ~comps) pages in
  {
    pages;
    fields =
      List.concat_map (fun (c : Lfm_tmpl.Component.t) -> Lfm_tmpl.Check.fields c.nodes) comps
      @ List.concat_map (fun (p : page) -> p.fields) pages;
    unused = (if whole then unused ~comps pages else []);
  }
