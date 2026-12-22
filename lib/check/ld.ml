(* JSON-LD 1.1 expansion, offline, for the subset structured data on pages uses: the Schema.org
   context (bundled), inline contexts of @vocab, @base, @language, prefixes and simple term
   definitions (@id, @type coercion, @set and @list containers), @graph, node and value objects,
   lists and sets. Anything beyond that (remote contexts, scoped contexts, @reverse, @nest,
   @included, maps by language or index) is not guessed at: the block is reported as not verified.
   The output follows the expanded form: absolute IRIs as keys, arrays everywhere, @type as an
   array of IRIs, values as {"@value"} or {"@id"}. *)
open Lfm_base

type finding = Structure of string | Context of string | Dropped of string

exception Invalid of string
exception Unsupported of string

type coerce = Plain | Id | Vocab | Typed of string

type term = {
  iri : string option;  (** [None]: mapped to null, so the property is dropped. *)
  coerce : coerce;
  list : bool;
  language : string option option;  (** [Some None]: no language for this term's strings. *)
}

type ctx = {
  vocab : string option;
  base : Href.t option;
  language : string option;
  schema : bool;  (** Schema.org's context is active. *)
  terms : (string * term) list;
}

let keywords =
  [
    "@base";
    "@container";
    "@context";
    "@direction";
    "@graph";
    "@id";
    "@import";
    "@included";
    "@index";
    "@json";
    "@language";
    "@list";
    "@nest";
    "@none";
    "@prefix";
    "@propagate";
    "@protected";
    "@reverse";
    "@set";
    "@type";
    "@value";
    "@version";
    "@vocab";
  ]

let keyword s = Strings.mem s keywords

(* Shaped like a keyword (@ and letters) but not one: processors ignore it. *)
let keyword_like s =
  String.length s > 1
  && s.[0] = '@'
  && String.for_all
       (fun c -> (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))
       (String.sub s 1 (String.length s - 1))

let schema_urls =
  [
    "http://schema.org";
    "https://schema.org";
    "http://schema.org/";
    "https://schema.org/";
    "http://schema.org/docs/jsonldcontext.json";
    "https://schema.org/docs/jsonldcontext.json";
    "http://schema.org/docs/jsonldcontext.jsonld";
    "https://schema.org/docs/jsonldcontext.jsonld";
  ]

let aliases = Strings.table Schema_org.aliases
let terms = Strings.table Schema_org.terms
let prefixes = Strings.table Schema_org.prefixes
let plain iri = { iri = Some iri; coerce = Plain; list = false; language = None }

(* A term of the active context: its own definitions first, then Schema.org's. *)
let find ctx k =
  match Strings.assoc_opt k ctx.terms with
  | Some t -> Some t
  | None when ctx.schema -> (
      match Strings.Tbl.find_opt aliases k with
      | Some kw -> Some (plain kw)
      | None -> (
          match Strings.Tbl.find_opt terms k with
          | Some compact -> (
              match String.index_opt compact ':' with
              | Some i ->
                  Option.map
                    (fun p ->
                      plain (p ^ String.sub compact (i + 1) (String.length compact - i - 1)))
                    (Strings.Tbl.find_opt prefixes (String.sub compact 0 i))
              | None -> None)
          | None -> Option.map plain (Strings.Tbl.find_opt prefixes k)))
  | None -> None

let absolute s =
  match String.index_opt s ':' with
  | Some i when i > 0 ->
      let scheme = String.sub s 0 i in
      String.for_all
        (fun c ->
          (c >= 'a' && c <= 'z')
          || (c >= 'A' && c <= 'Z')
          || (c >= '0' && c <= '9')
          || c = '+' || c = '-' || c = '.')
        scheme
  | _ -> false

(* IRI expansion: [vocab] for properties and types, [doc] for @id values (relative to the base). *)
let expand_iri ctx ?(vocab = false) ?(doc = false) s =
  if keyword s then Some s
  else if keyword_like s then None
  else
    match if vocab then find ctx s else None with
    | Some t -> t.iri
    | None -> (
        match String.index_opt s ':' with
        | Some i when i > 0 -> (
            let prefix = String.sub s 0 i
            and suffix = String.sub s (i + 1) (String.length s - i - 1) in
            if prefix = "_" || String.starts_with ~prefix:"//" suffix then Some s
            else
              match find ctx prefix with
              | Some { iri = Some p; _ } when not (keyword p) -> Some (p ^ suffix)
              | _ -> Some s)
        | _ -> (
            match (vocab, ctx.vocab) with
            | true, Some v -> Some (v ^ s)
            | _ when doc -> (
                match ctx.base with
                | Some b -> (
                    match Href.parse ~base:b s with Ok h -> Some (Href.href h) | Error _ -> Some s)
                | None -> Some s)
            | _ -> None))

(* ── Contexts ── *)

let rec context ctx (local : Json.t) =
  match local with
  | `Null -> { ctx with vocab = None; language = None; schema = false; terms = [] }
  | `String s when Strings.mem s schema_urls ->
      { ctx with schema = true; vocab = Some Schema_org.vocab }
  | `String s -> raise (Unsupported (Printf.sprintf "the remote context %s" s))
  | `List l -> List.fold_left context ctx l
  | `Assoc members ->
      let ctx =
        List.fold_left
          (fun ctx (k, v) ->
            match (k, v) with
            | "@vocab", `Null -> { ctx with vocab = None }
            | "@vocab", `String s ->
                {
                  ctx with
                  vocab =
                    (if s = "" then Option.map Href.href ctx.base
                     else expand_iri ctx ~vocab:true ~doc:true s);
                }
            | "@base", `Null -> { ctx with base = None }
            | "@base", `String s ->
                let base =
                  match ctx.base with Some b -> Href.parse ~base:b s | None -> Href.parse s
                in
                { ctx with base = Result.to_option base }
            | "@language", `Null -> { ctx with language = None }
            | "@language", `String s -> { ctx with language = Some s }
            | "@version", (`Float 1.1 | `String "1.1") -> ctx
            | ("@vocab" | "@base" | "@language" | "@version"), _ ->
                raise (Invalid (Printf.sprintf "%s in a context has the wrong type." k))
            | ("@direction" | "@propagate" | "@protected" | "@import"), _ ->
                raise (Unsupported (k ^ " in a context"))
            | k, _ when keyword k -> raise (Invalid (Printf.sprintf "A context cannot hold %s." k))
            | _ -> ctx)
          ctx members
      in
      (* Terms may use each other as prefixes, in any order: each is defined when first needed. *)
      let raw = List.filter (fun (k, _) -> k = "" || k.[0] <> '@') members in
      let defined = Hashtbl.create 8 and busy = Hashtbl.create 8 in
      let rec define k =
        match Hashtbl.find_opt defined k with
        | Some t -> Some t
        | None -> (
            match Strings.assoc_opt k raw with
            | None -> None
            | Some v ->
                if Hashtbl.mem busy k then
                  raise
                    (Invalid
                       (Printf.sprintf "The term %s is defined through itself." (Text.quote k)));
                Hashtbl.replace busy k ();
                if k = "" then raise (Invalid "A term has an empty name.");
                if keyword k then
                  raise (Invalid (Printf.sprintf "The context redefines the keyword %s." k));
                let lookup =
                  { ctx with terms = Hashtbl.fold (fun k t acc -> (k, t) :: acc) defined ctx.terms }
                in
                let iri_of s =
                  (* Prefixes defined in this same context count. *)
                  match String.index_opt s ':' with
                  | Some i
                    when i > 0
                         && not
                              (String.starts_with ~prefix:"//"
                                 (String.sub s (i + 1) (String.length s - i - 1))) -> (
                      let p = String.sub s 0 i in
                      match if p <> k then define p else None with
                      | Some { iri = Some pi; _ } ->
                          Some (pi ^ String.sub s (i + 1) (String.length s - i - 1))
                      | _ -> expand_iri lookup ~vocab:true s)
                  | _ -> (
                      match if s <> k then define s else None with
                      | Some t -> t.iri
                      | None -> expand_iri lookup ~vocab:true s)
                in
                let default () =
                  if String.contains k ':' then expand_iri lookup ~vocab:true k
                  else
                    match ctx.vocab with
                    | Some v -> Some (v ^ k)
                    | None ->
                        raise
                          (Invalid
                             (Printf.sprintf "The term %s has no IRI and no @vocab applies."
                                (Text.quote k)))
                in
                let t =
                  match v with
                  | `Null -> { iri = None; coerce = Plain; list = false; language = None }
                  | `String s -> plain' (iri_of s)
                  | `Assoc d ->
                      List.iter
                        (fun (dk, _) ->
                          match dk with
                          | "@id" | "@type" | "@container" | "@language" -> ()
                          | "@reverse" | "@context" | "@nest" | "@prefix" | "@index" | "@protected"
                          | "@direction" ->
                              raise (Unsupported (dk ^ " in a term definition"))
                          | _ ->
                              raise
                                (Invalid
                                   (Printf.sprintf "The term %s has the unknown key %s."
                                      (Text.quote k) dk)))
                        d;
                      let iri =
                        match Strings.assoc_opt "@id" d with
                        | Some `Null -> None
                        | Some (`String s) -> iri_of s
                        | Some _ ->
                            raise
                              (Invalid
                                 (Printf.sprintf "The @id of the term %s is not a string."
                                    (Text.quote k)))
                        | None -> default ()
                      in
                      let coerce =
                        match Strings.assoc_opt "@type" d with
                        | None -> Plain
                        | Some (`String "@id") -> Id
                        | Some (`String "@vocab") -> Vocab
                        | Some (`String ("@json" | "@none")) ->
                            raise (Unsupported "@json and @none value types")
                        | Some (`String s) -> (
                            match iri_of s with
                            | Some i -> Typed i
                            | None ->
                                raise
                                  (Invalid
                                     (Printf.sprintf "The @type of the term %s is not an IRI."
                                        (Text.quote k))))
                        | Some _ ->
                            raise
                              (Invalid
                                 (Printf.sprintf "The @type of the term %s is not a string."
                                    (Text.quote k)))
                      in
                      let list =
                        match Strings.assoc_opt "@container" d with
                        | None | Some (`String "@set") -> false
                        | Some (`String "@list") -> true
                        | Some (`List [ `String "@set" ]) -> false
                        | Some (`List [ `String "@list" ]) -> true
                        | Some (`String _ | `List _) -> raise (Unsupported "@container maps")
                        | Some _ ->
                            raise
                              (Invalid
                                 (Printf.sprintf "The @container of the term %s is malformed."
                                    (Text.quote k)))
                      in
                      let language =
                        match Strings.assoc_opt "@language" d with
                        | None -> None
                        | Some `Null -> Some None
                        | Some (`String l) -> Some (Some l)
                        | Some _ ->
                            raise
                              (Invalid
                                 (Printf.sprintf "The @language of the term %s is not a string."
                                    (Text.quote k)))
                      in
                      { iri; coerce; list; language }
                  | _ ->
                      raise
                        (Invalid
                           (Printf.sprintf
                              "The definition of the term %s is not a string or object."
                              (Text.quote k)))
                in
                Hashtbl.remove busy k;
                Hashtbl.replace defined k t;
                Some t)
      and plain' iri = { iri; coerce = Plain; list = false; language = None } in
      List.iter (fun (k, _) -> ignore (define k)) raw;
      { ctx with terms = List.map (fun (k, _) -> (k, Hashtbl.find defined k)) raw @ ctx.terms }
  | _ -> raise (Invalid "A @context is not a string, object, array or null.")

(* ── Expansion ── *)

let scalar = function `String _ | `Int _ | `Float _ | `Bool _ -> true | _ -> false

let rec expand ctx (prop : term option) dropped (v : Json.t) : Json.t list =
  match v with
  | `Null -> []
  | (`String _ | `Int _ | `Float _ | `Bool _) as s -> (
      match prop with
      | None -> []
      | Some t -> (
          match (t.coerce, s) with
          | Id, `String str ->
              [
                `Assoc
                  [ ("@id", `String (Option.value ~default:str (expand_iri ctx ~doc:true str))) ];
              ]
          | Vocab, `String str ->
              [
                `Assoc
                  [
                    ( "@id",
                      `String (Option.value ~default:str (expand_iri ctx ~vocab:true ~doc:true str))
                    );
                  ];
              ]
          | Typed ty, _ -> [ `Assoc [ ("@value", s); ("@type", `String ty) ] ]
          | _, `String _ -> (
              let lang = match t.language with Some l -> l | None -> ctx.language in
              match lang with
              | Some l -> [ `Assoc [ ("@value", s); ("@language", `String l) ] ]
              | None -> [ `Assoc [ ("@value", s) ] ])
          | _ -> [ `Assoc [ ("@value", s) ] ]))
  | `List l ->
      let items =
        List.concat_map (expand ctx (Option.map (fun t -> { t with list = false }) prop) dropped) l
      in
      if match prop with Some t -> t.list | None -> false then [ `Assoc [ ("@list", `List items) ] ]
      else items
  | `Assoc o ->
      let ctx = match Strings.assoc_opt "@context" o with Some c -> context ctx c | None -> ctx in
      (* Keys as the context reads them: aliases become keywords. *)
      let key k =
        match find ctx k with Some { iri = Some kw; _ } when keyword kw -> kw | _ -> k
      in
      let o = List.map (fun (k, v) -> (key k, v)) o in
      if Strings.mem_assoc "@value" o then begin
        List.iter
          (fun (k, _) ->
            if
              not
                (Text.one_of k
                   [ "@value"; "@type"; "@language"; "@index"; "@direction"; "@context" ])
            then raise (Invalid (Printf.sprintf "A value object has the key %s." k)))
          o;
        let value = Strings.assoc "@value" o in
        if not (scalar value || value = `Null) then
          raise (Invalid "An @value is not a string, number or boolean.");
        (match Strings.assoc_opt "@language" o with
        | Some (`String _) | None -> ()
        | Some _ -> raise (Invalid "An @language is not a string."));
        let ty =
          match Strings.assoc_opt "@type" o with
          | None -> []
          | Some (`String "@json") -> raise (Unsupported "@json values")
          | Some (`String s) -> (
              match expand_iri ctx ~vocab:true ~doc:true s with
              | Some i -> [ ("@type", `String i) ]
              | None -> raise (Invalid "A value's @type is not an IRI."))
          | Some _ -> raise (Invalid "A value's @type is not a string.")
        in
        if value = `Null then []
        else
          [
            `Assoc
              ((("@value", value) :: ty)
              @ List.filter (fun (k, _) -> k = "@language" || k = "@index") o);
          ]
      end
      else if Strings.mem_assoc "@list" o then
        [
          `Assoc
            [
              ( "@list",
                `List
                  (List.concat_map
                     (expand ctx (Option.map (fun t -> { t with list = false }) prop) dropped)
                     (match Strings.assoc "@list" o with `List l -> l | x -> [ x ])) );
            ];
        ]
      else if Strings.mem_assoc "@set" o then expand ctx prop dropped (Strings.assoc "@set" o)
      else begin
        let out = ref [] in
        let put k v =
          match Strings.assoc_opt k !out with
          | Some (`List old) -> out := (k, `List (old @ v)) :: List.remove_assoc k !out
          | _ -> out := (k, `List v) :: !out
        in
        List.iter
          (fun (k, v) ->
            match k with
            | "@context" | "@index" -> ()
            | "@id" -> (
                match v with
                | `String s ->
                    out :=
                      ("@id", `String (Option.value ~default:s (expand_iri ctx ~doc:true s)))
                      :: !out
                | _ -> raise (Invalid "An @id is not a string."))
            | "@type" ->
                let one = function
                  | `String s -> (
                      match expand_iri ctx ~vocab:true ~doc:true s with
                      | Some i -> `String i
                      | None ->
                          raise
                            (Invalid (Printf.sprintf "The @type %s is not an IRI." (Text.quote s))))
                  | _ -> raise (Invalid "An @type is not a string or array of strings.")
                in
                put "@type" (match v with `List l -> List.map one l | v -> [ one v ])
            | "@graph" -> put "@graph" (expand ctx None dropped v)
            | "@reverse" | "@included" | "@nest" | "@json" | "@direction" ->
                raise (Unsupported (k ^ " in a node"))
            | "@language" | "@value" | "@list" | "@set" ->
                raise (Invalid (Printf.sprintf "%s is not allowed in a node." k))
            | "" -> raise (Invalid "A property has an empty name.")
            | k when keyword k || keyword_like k -> ()
            | k -> (
                let t = find ctx k in
                match match t with Some t -> t.iri | None -> expand_iri ctx ~vocab:true k with
                | Some iri when absolute iri || String.starts_with ~prefix:"_:" iri ->
                    let t = match t with Some t -> t | None -> plain iri in
                    put iri (expand ctx (Some t) dropped v)
                | _ -> dropped := k :: !dropped))
          (List.sort (fun (a, _) (b, _) -> compare a b) o);
        [ `Assoc (List.rev !out) ]
      end

let bounded (v : Json.t) =
  let count = ref 0 in
  let rec go depth v =
    incr count;
    depth <= 128 && !count <= 100_000
    &&
    match v with
    | `List l -> List.for_all (go (depth + 1)) l
    | `Assoc m -> List.for_all (fun (_, v) -> go (depth + 1) v) m
    | _ -> true
  in
  go 0 v

let blank = { vocab = None; base = None; language = None; schema = false; terms = [] }

(* A top-level node that says nothing but its @id, or a free value, is not data. *)
let data = function
  | `Assoc [ ("@id", _) ] | `Assoc [] -> false
  | `Assoc m -> not (Strings.mem_assoc "@value" m || Strings.mem_assoc "@list" m)
  | _ -> false

let run ~base (doc : Json.t) =
  match doc with
  | `Assoc _ | `List _ -> (
      if not (bounded doc) then
        ([], [ Structure "The JSON-LD exceeds depth 128 or 100,000 values." ])
      else
        let ctx =
          { blank with base = Option.bind base (fun b -> Result.to_option (Href.parse b)) }
        in
        let dropped = ref [] in
        match expand ctx None dropped doc with
        | nodes ->
            let nodes =
              List.concat_map (function `Assoc [ ("@graph", `List g) ] -> g | n -> [ n ]) nodes
              |> List.filter data
            in
            let findings =
              (match List.sort_uniq compare !dropped with
                | [] -> []
                | l ->
                    [
                      Dropped
                        (Printf.sprintf
                           "JSON-LD processors drop %s: no @context or @vocab defines %s."
                           (String.concat ", " (List.map Text.quote l))
                           (if List.length l = 1 then "it" else "them"));
                    ])
              @ if nodes = [] then [ Dropped "The JSON-LD expands to no node data." ] else []
            in
            (nodes, findings)
        | exception Invalid m -> ([], [ Structure m ])
        | exception Unsupported what ->
            ( [],
              [
                Context
                  (Printf.sprintf
                     "The JSON-LD uses %s, which lfm does not expand offline, so it was not \
                      checked."
                     what);
              ] ))
  | _ -> ([], [ Structure "The JSON-LD root is not an object or array." ])

(* ── Reading the expanded graph ── *)

let schema_iri name = [ "http://schema.org/" ^ name; "https://schema.org/" ^ name ]

let values (node : Json.t) name =
  match node with
  | `Assoc m ->
      List.concat_map
        (fun k -> match Strings.assoc_opt k m with Some (`List l) -> l | _ -> [])
        (schema_iri name)
  | _ -> []

let types (node : Json.t) =
  match node with
  | `Assoc m -> (
      match Strings.assoc_opt "@type" m with
      | Some (`List l) -> List.filter_map (function `String s -> Some s | _ -> None) l
      | _ -> [])
  | _ -> []

let has_type node names =
  List.exists (fun t -> List.exists (fun n -> Strings.mem t (schema_iri n)) names) (types node)

let id (node : Json.t) =
  match node with
  | `Assoc m -> ( match Strings.assoc_opt "@id" m with Some (`String s) -> Some s | _ -> None)
  | _ -> None

let text (v : Json.t) =
  match v with
  | `Assoc m -> (
      match Strings.assoc_opt "@value" m with
      | Some (`String s) -> Some s
      | Some (`Int i) -> Some (string_of_int i)
      | Some (`Float f) -> Some (Json.shortest_float f)
      | _ -> ( match Strings.assoc_opt "@id" m with Some (`String s) -> Some s | _ -> None))
  | _ -> None

(* ── Tests ── *)

let%fixture ex ?(base = "https://x.dev/p/") s =
  match Json.of_string s with Ok j -> run ~base:(Some base) j | Error e -> failwith e

let%test "Schema.org expands exactly: vocabulary, aliases, prefixes, relative ids" =
  match
    ex
      {|{"@context":"https://schema.org","@type":"Organization","id":"#org","name":"Acme","sameAs":"https://a.dev","foaf:nick":"A","url":{"@id":"/"}}|}
  with
  | [ `Assoc m ], [] ->
      Strings.assoc "@id" m = `String "https://x.dev/p/#org"
      && Strings.assoc "@type" m = `List [ `String "http://schema.org/Organization" ]
      && Strings.assoc "http://schema.org/name" m = `List [ `Assoc [ ("@value", `String "Acme") ] ]
      && Strings.assoc "http://schema.org/sameAs" m
         = `List [ `Assoc [ ("@value", `String "https://a.dev") ] ]
      && Strings.mem_assoc "http://xmlns.com/foaf/0.1/nick" m
      && Strings.assoc "http://schema.org/url" m
         = `List [ `Assoc [ ("@id", `String "https://x.dev/") ] ]
  | _ -> false

let%test "graphs, inline contexts, coercion and lists" =
  (match
     ex
       {|{"@context":[{"ex":"https://ex.dev/","home":{"@id":"ex:home","@type":"@id"},"tags":{"@id":"ex:tags","@container":"@list"}},"https://schema.org"],"@graph":[{"@type":"WebSite","@id":"/#site","home":"/x","tags":["a","b"]},{"@id":"/#lone"}]}|}
   with
    | [ `Assoc m ], [] ->
        Strings.assoc "https://ex.dev/home" m
        = `List [ `Assoc [ ("@id", `String "https://x.dev/x") ] ]
        && Strings.assoc "https://ex.dev/tags" m
           = `List
               [
                 `Assoc
                   [
                     ( "@list",
                       `List
                         [ `Assoc [ ("@value", `String "a") ]; `Assoc [ ("@value", `String "b") ] ]
                     );
                   ];
               ]
    | _ -> false)
  && (match ex {|{"name":"x"}|} with
    | [], [ Dropped a; Dropped b ] -> Text.contains a "\"name\"" && Text.contains b "no node data"
    | _ -> false)
  && (match ex {|{"@context":"https://example.dev/ctx","name":"x"}|} with
    | [], [ Context m ] -> Text.contains m "remote context"
    | _ -> false)
  && (match ex {|{"@context":"https://schema.org","@id":5}|} with
    | [], [ Structure m ] -> m = "An @id is not a string."
    | _ -> false)
  && (match
        ex {|{"@context":"https://schema.org","@type":"Thing","name":{"@value":"x","bad":1}}|}
      with
    | [], [ Structure _ ] -> true
    | _ -> false)
  && (match ex "[1,2]" with [], [ Dropped _ ] -> true | _ -> false)
  &&
  match ex {|{"@context":{"@reverse":1}}|} with
  | _, [ Context _ ] | _, [ Structure _ ] -> true
  | _ -> false

let%prop "any JSON: an answer, never an exception [budget 300ms: random documents]" =
 fun (s : string) ->
  (match Json.of_string s with Ok j -> ignore (run ~base:None j) | Error _ -> ());
  ignore
    (run ~base:None
       (`Assoc [ ("@context", `String "https://schema.org"); (s, `String s); ("@type", `String s) ]));
  true
