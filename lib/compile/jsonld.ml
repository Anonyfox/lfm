(* The jsonld config key rendered into the page's one JSON-LD block (5.7). *)
open Lfm_base
module H = Lfm_html.Html
module V = Lfm_tmpl.Value

let empty =
  Rule.define "jsonld.empty" ~severity:Severity.Warning
    "A jsonld value selects content, not null or an empty string."
    ~help:
      "Warns when a string of jsonld in lfm.json is exactly one value, and that value is null or \
       empty. Search engines read an empty name or price as missing data, or as a mistake. Point \
       the template at the field that holds the content, or remove the property."

(* Handwritten blocks: in the page's templates or in a component's. *)
let handwritten html =
  let out = ref [] in
  let rec go = function
    | H.Element { name = "script"; attrs; at; _ }
      when Text.equal_ci
             (String.trim (Option.value ~default:"" (H.Attr.get attrs "type")))
             "application/ld+json" ->
        out :=
          Rule.at Lfm_check.Jsonld_rules.block at.file ~line:at.line
            "A handwritten JSON-LD block is in the template."
            ~fix:
              "Move its data to jsonld in lfm.json (strings there are templates), and delete the \
               script."
          :: !out
    | H.Element { children; _ } | H.Origin (_, children) -> List.iter go children
    | _ -> ()
  in
  List.iter go html;
  List.rev !out

(* `<` never appears raw, so the block cannot end early or open a comment. *)
let script_text s = Text.replace_all s ~sub:"<" ~by:"\\u003c"

let render env ~file v =
  let errors = ref [] and warnings = ref [] in
  let rec go path (v : V.t) : Json.t =
    match v with
    | V.Str s when Text.contains s "{{" || Text.contains s "{%" -> (
        let r =
          Result.bind (Lfm_tmpl.Parser.parse ~file s) (fun t ->
              Result.bind (Lfm_tmpl.Structure.build_text t) (fun parts ->
                  Result.map (fun j -> (parts, j)) (Lfm_tmpl.Render.json env ~file parts)))
        in
        match r with
        | Ok (parts, j) ->
            (match
               ( List.filter
                   (function Lfm_tmpl.Structure.Lit s -> String.trim s <> "" | _ -> true)
                   parts,
                 j )
             with
            | [ Lfm_tmpl.Structure.Hole _ ], (`Null | `String "") ->
                warnings :=
                  Rule.at empty file
                    (Printf.sprintf "%s selects %s." path
                       (if j = `Null then "null" else "an empty string"))
                    ~fix:"Point it at the field that holds the content, or remove the property."
                  :: !warnings
            | _ -> ());
            j
        | Error d ->
            errors := { d with message = path ^ ": " ^ d.message } :: !errors;
            `Null)
    | V.Str s -> `String s
    | V.Int i -> `Int i
    | V.Float f -> `Float f
    | V.Bool b -> `Bool b
    | V.None_ -> `Null
    | V.List l -> `List (List.mapi (fun k x -> go (Printf.sprintf "%s[%d]" path k) x) l)
    | V.Map m -> `Assoc (List.map (fun (k, x) -> (k, go (path ^ "." ^ k) x)) m)
    | V.Markup _ -> `Null
  in
  let j = go "jsonld" v in
  (j, List.rev !warnings, List.rev !errors)

let place env ~file page html =
  match handwritten html with
  | _ :: _ as errors -> Error errors
  | [] -> (
      match page with
      | V.Map m -> (
          match List.assoc_opt "jsonld" m with
          | None | Some V.None_ -> Ok (html, [])
          | Some v -> (
              match render env ~file v with
              | j, warnings, [] ->
                  let block =
                    H.Element
                      {
                        name = "script";
                        attrs = [ ("type", Some "application/ld+json") ];
                        children = [ H.Raw (script_text (Json.to_string j)) ];
                        self_closing = false;
                        at = H.nowhere;
                      }
                  in
                  Ok (Head.insert ~after:(fun _ -> false) [ block ] html, warnings)
              | _, _, errors -> Error errors))
      | _ -> Ok (html, []))

(* ── Tests ── *)

let%fixture placed ?(page = []) jsonld =
  let page =
    V.Map
      ((("title", V.Str "T") :: ("price", V.Int 990) :: ("none", V.None_) :: page)
      @ [ ("jsonld", jsonld) ])
  in
  let env =
    Lfm_tmpl.Render.make_env ~globals:[ ("page", page); ("site", V.Map []) ] ~site:(V.Map []) ()
  in
  let html =
    [
      H.Element
        {
          name = "html";
          attrs = [];
          self_closing = false;
          at = H.nowhere;
          children =
            [
              H.Element
                { name = "head"; attrs = []; children = []; self_closing = false; at = H.nowhere };
            ];
        };
    ]
  in
  place env ~file:"p/lfm.json" page html

let%test "strings are templates: one value keeps its type, text splices; < is escaped" =
  match
    placed
      (V.Map
         [
           ("@context", V.Str "https://schema.org");
           ("name", V.Str "{{ page.title }} </script>");
           ("price", V.Str "{{ page.price }}");
           ("n", V.Int 3);
         ])
  with
  | Ok (html, []) ->
      let s = H.to_string html in
      Text.contains s
        {|<script type="application/ld+json">{"@context":"https://schema.org","name":"T \u003c/script>","price":990,"n":3}</script>|}
  | _ -> false

let%test "missing values, blocks and empty selections are findings" =
  (match placed (V.Map [ ("name", V.Str "{{ page.nope }}") ]) with
    | Error [ d ] ->
        Rule_id.to_string d.rule = "template.bindings" && Text.contains d.message "jsonld.name"
    | _ -> false)
  && (match placed (V.Map [ ("name", V.Str "{% if page.title %}x{% endif %}") ]) with
    | Error [ _ ] -> true
    | _ -> false)
  && (match placed (V.Map [ ("name", V.Str "{{ page.none }}") ]) with
    | Ok (_, [ w ]) -> Rule_id.to_string w.rule = "jsonld.empty"
    | _ -> false)
  &&
  match
    handwritten
      [
        H.Element
          {
            name = "script";
            attrs = [ ("type", Some "application/ld+json") ];
            children = [];
            self_closing = false;
            at = { file = "c.html"; line = 4 };
          };
      ]
  with
  | [ d ] -> Rule_id.to_string d.rule = "jsonld.block"
  | _ -> false
