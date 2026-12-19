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
  tagged : (string * string) list;
}

type t = { pages : page list; fields : string list; unused : Diagnostic.t list }

let none = { pages = []; fields = []; unused = [] }
let parsed = Stage.create ()

(* Rendered elements retain source lines. Only diagnostics retain columns. Compare the
   lexer’s tokens (including trimmed text), so a comment moving tags along the same line
   does not invalidate every clean caller. A page with diagnostics needs exact positions. *)
let lines src =
  Lfm_tmpl.Lexer.tokens (Text.strip_bom src)
  |> List.map (function
    | Lfm_tmpl.Lexer.Text (s, loc) -> (loc.line, None, s)
    (* Its own kind of text: raw bytes and the same text outside raw render differently. *)
    | Verbatim (s, loc) -> (loc.line, None, "\000" ^ s)
    | Tag { kind; body; loc; _ } -> (loc.line, Some kind, body))

type component = Lfm_tmpl.Component.t * (int * Lfm_tmpl.Lexer.kind option * string) list

let definition ((c, _) : component) = c

let components root names =
  List.fold_left
    (fun (acc, errs) name ->
      let dir = Filename.concat (Filename.concat root "_shared") name in
      let file = Filename.concat dir (name ^ ".html") in
      let result =
        Stage.get parsed file () @@ fun () ->
        match Lfm_tmpl.Check.component_name name with
        | Error (what, fix) -> Error [ Rule.at Compile_rules.component_name dir what ~fix ]
        | Ok () -> (
            match Fs.read file with
            | None ->
                Error
                  [
                    Rule.at Compile_rules.component_missing file
                      (Printf.sprintf "_shared/%s/ has no %s.html." name name)
                      ~fix:(Printf.sprintf "Add %s.html, or remove the folder." name);
                  ]
            | Some src -> (
                match Result.bind (Lfm_tmpl.Parser.parse ~file src) Lfm_tmpl.Structure.build with
                | Error d -> Error [ d ]
                | Ok nodes ->
                    Result.map (fun c -> (c, lines src)) (Lfm_tmpl.Check.infer ~name ~file nodes)))
      in
      match result with Ok c -> (c :: acc, errs) | Error ds -> (acc, List.rev_append ds errs))
    ([], []) names

(* ── Rendering one page: the fields it reads, the components it used, its tree or findings ── *)

let reads_site nodes =
  let found = ref false in
  Lfm_tmpl.Structure.iter nodes ~expr:(fun (e : Lfm_tmpl.Ast.expr) ->
      match e.e with Var "site" -> found := true | _ -> ());
  !found

let render_page ~site ~site_shape ~comps ((p : Discover.page), page_v) =
  (* JSON-LD and link parameters may themselves contain template expressions. *)
  let sees_site =
    ref
      (match page_v with
      | Lfm_tmpl.Value.Map m ->
          List.mem_assoc "jsonld" m || List.mem_assoc Lfm_site.Schema.Key.link_params m
      | _ -> false)
  in
  let tagged = ref [] in
  let warnings = ref [] in
  let used = ref [] and fields = ref [] and calls = ref None and empty = ref [] in
  let file = Discover.template p in
  let result =
    match Fs.read file with
    | None ->
        Error
          [
            (if Fs.exists file then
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
            if reads_site nodes then sees_site := true;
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
                    let config = Filename.concat p.dir "lfm.json" in
                    match
                      Result.bind (Jsonld.place env ~file:config page_v html) (fun (html, w) ->
                          Result.map
                            (fun (html, t, w') -> (html, t, w @ w'))
                            (Link_params.place env ~file:config page_v html))
                    with
                    | Ok (html, t, w) ->
                        tagged := t;
                        (* A component rendered many times warns as often: each once. *)
                        warnings :=
                          w @ Alternates.handwritten page_v html @ List.sort_uniq compare !empty;
                        Ok (html, !used)
                    | Error ds -> Error ds)
                | Error d -> Error [ d ])))
  in
  ( {
      page = p;
      value = page_v;
      result;
      warnings = !warnings;
      fields = !fields;
      calls = !calls;
      tagged = !tagged;
    },
    !sees_site )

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

let rendered = Stage.create ()

let run ?(par = Lfm_par.sequential) ~site ~site_shape ~comps ~whole pages =
  (* Include calls in untaken branches and in the bodies of components, even when a missing
     component stopped the checker. A cycle is already a finding. *)
  let graph =
    List.map
      (fun ((c : Lfm_tmpl.Component.t), tokens) ->
        (c.name, ((c, tokens), Lfm_tmpl.Check.calls c.nodes)))
      comps
  in
  let comps = List.map fst comps in
  let reached calls =
    let rec visit seen name =
      if List.mem_assoc name seen then seen
      else
        match List.assoc_opt name graph with
        | None -> (name, None) :: seen
        | Some (c, next) -> List.fold_left visit ((name, Some c) :: seen) next
    in
    List.fold_left visit [] (Option.value calls ~default:[])
  in
  let pages =
    Lfm_par.map par
      (fun ((p, v) as args) ->
        let valid_value (page, used, model) =
          Option.fold ~none:true ~some:(fun seen -> compare site seen = 0) model
          && List.equal
               (fun (n, a) (m, b) ->
                 n = m
                 && Option.equal
                      (fun (c, x) (d, y) ->
                        c == d
                        || compare c d = 0
                        || (Result.is_ok page.result && page.warnings = [] && x = y))
                      a b)
               used (reached page.calls)
        in
        let page, used, model =
          Stage.get ~valid_value rendered (Discover.template p) (p, v) (fun () ->
              let page, sees_site = render_page ~site ~site_shape ~comps args in
              let used = reached page.calls in
              let reads =
                sees_site
                || List.exists
                     (function
                       | _, Some ((c : Lfm_tmpl.Component.t), _) -> reads_site c.nodes | _ -> false)
                     used
              in
              (page, used, if reads then Some site else None))
        in
        Stage.depend p.dir
          (List.map (fun (name, _) -> "_shared/" ^ name) used
          @ if Option.is_some model then [ "site.pages" ] else []);
        page)
      pages
  in
  {
    pages;
    fields =
      List.concat_map (fun (c : Lfm_tmpl.Component.t) -> Lfm_tmpl.Check.fields c.nodes) comps
      @ List.concat_map (fun (p : page) -> p.fields) pages;
    unused = (if whole then unused ~comps pages else []);
  }

let%test "a comment moving columns retains render inputs, moving lines or trimming text does not" =
  let before = lines "<i>{{ x }}</i>" in
  before = lines "{# note #}<i>{{ x }}</i>"
  && before <> lines "{# note\n #}<i>{{ x }}</i>"
  && lines "a {#- x #}b" <> lines "a {# x #}b"
