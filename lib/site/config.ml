module J = Lfm_base.Json_src

type source = Root | Page
type origin = { file : string; span : J.span; source : source }

type t = { value : value; origin : origin }

and value =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | Array of t list
  | Object of (string * member) list

and member = { key_origin : origin; v : t }

let location (o : origin) = Lfm_base.Json_src.location ~file:o.file o.span

let rec of_source ~source ~file (s : J.t) =
  let o span = { file; span; source } in
  let value =
    match s.value with
    | J.Null -> Null
    | J.Bool b -> Bool b
    | J.Int i -> Int i
    | J.Float f -> Float f
    | J.String x -> String x
    | J.Array l -> Array (List.map (of_source ~source ~file) l)
    | J.Object l ->
        Object
          (List.map
             (fun ((k : J.key), v) ->
               (k.name, { key_origin = o k.key_span; v = of_source ~source ~file v }))
             l)
  in
  { value; origin = o s.span }

(* A config file's text: one JSON object, the site's root config when the file is lfm-root.json. *)
let parse ~file text =
  (* A profile's overlay of the root config (lfm-root.preview.json) speaks for the root too. *)
  let source =
    let b = Filename.basename file in
    if
      b = "lfm-root.json"
      || (String.starts_with ~prefix:"lfm-root." b && Filename.check_suffix b ".json")
    then Root
    else Page
  in
  match J.parse ~file text with
  | Error ds -> Error ds
  | Ok ({ value = Object _; _ } as v) -> Ok (of_source ~source ~file v)
  | Ok v ->
      Error
        [
          Lfm_base.Rule.report Lfm_base.Base_rules.config_invalid ~at:(J.location ~file v.span)
            (Filename.basename file ^ " holds one JSON object, not another kind of value.")
            ~fix:"Wrap the settings in { … }; an empty config is {}.";
        ]

(* A page's null removes a key; where nothing is merged under it, there is nothing to remove, and the
   null goes too, at any depth. *)
let rec strip_nulls t =
  match t.value with
  | Object l ->
      {
        t with
        value =
          Object
            (List.filter_map
               (fun (k, m) ->
                 if m.v.value = Null then None else Some (k, { m with v = strip_nulls m.v }))
               l);
      }
  | _ -> t

let rec merge ~root ~page =
  match (root.value, page.value) with
  | Object rs, Object ps ->
      (* Each side indexed by key, so a large map merges in linear time. *)
      let index l =
        let t = Hashtbl.create (List.length l) in
        List.iter (fun (k, m) -> if not (Hashtbl.mem t k) then Hashtbl.replace t k m) l;
        t
      in
      let in_page = index ps and in_root = index rs in
      (* Root keys in root order: merged with the page's value, replaced, or removed by its null. *)
      let from_root =
        List.filter_map
          (fun (k, rm) ->
            match Hashtbl.find_opt in_page k with
            | None -> Some (k, rm)
            | Some { v = { value = Null; _ }; _ } -> None
            | Some pm -> Some (k, { pm with v = merge ~root:rm.v ~page:pm.v }))
          rs
      in
      (* Then keys new in the page, in page order; a null for a key the root lacks removes nothing. *)
      let fresh =
        List.filter_map
          (fun (k, pm) ->
            if Hashtbl.mem in_root k || pm.v.value = Null then None
            else Some (k, { pm with v = strip_nulls pm.v }))
          ps
      in
      { value = Object (from_root @ fresh); origin = page.origin }
  | _ -> strip_nulls page

let rec get t = function
  | [] -> Some t
  | k :: rest -> (
      match t.value with
      | Object l -> Option.bind (List.assoc_opt k l) (fun m -> get m.v rest)
      | _ -> None)

(* A dotted key as lfm config takes it: keys may hold dots themselves (rule IDs such as design.mono),
   so at each object the longest key that the rest of the path starts with is taken. *)
let rec find t key =
  if key = "" then Some t
  else
    match t.value with
    | Object l ->
        List.filter
          (fun (k, _) ->
            k = key
            || (String.length key > String.length k + 1 && String.starts_with ~prefix:(k ^ ".") key))
          l
        |> List.sort (fun (a, _) (b, _) -> compare (String.length b) (String.length a))
        |> List.find_map (fun (k, m) ->
            let rest =
              if k = key then ""
              else String.sub key (String.length k + 1) (String.length key - String.length k - 1)
            in
            find m.v rest)
    | _ -> None

let flatten t =
  let acc = ref [] in
  let rec go path t =
    match t.value with
    | Object [] -> acc := (path, t) :: !acc
    | Object l -> List.iter (fun (k, m) -> go (if path = "" then k else path ^ "." ^ k) m.v) l
    | _ -> acc := (path, t) :: !acc
  in
  go "" t;
  List.rev !acc

let rec to_json t : Lfm_base.Json.t =
  match t.value with
  | Null -> `Null
  | Bool b -> `Bool b
  | Int i -> `Int i
  | Float f -> `Float f
  | String s -> `String s
  | Array l -> `List (List.map to_json l)
  | Object l -> `Assoc (List.map (fun (k, m) -> (k, to_json m.v)) l)

(* ── Tests ── *)

let%fixture cfg file s = match parse ~file s with Ok c -> c | Error _ -> failwith s
let%fixture show t = Lfm_base.Json.to_string (to_json t)

let%fixture root () =
  cfg "lfm-root.json"
    {|{"url":"https://x.dev/","budgets":{"cssKiB":20,"jsKiB":50},"offers":{"a":{"sku":"a"}},"tags":[1,2]}|}

let%test "objects merge key by key; other values replace; order is root then page" =
  let root = root () in
  let page = cfg "lfm.json" {|{"title":"P","budgets":{"cssKiB":10},"tags":[3]}|} in
  show (merge ~root ~page)
  = {|{"url":"https://x.dev/","budgets":{"cssKiB":10,"jsKiB":50},"offers":{"a":{"sku":"a"}},"tags":[3],"title":"P"}|}

let%test "null removes an inherited key" =
  let root = root () in
  let page = cfg "lfm.json" {|{"offers":null,"nothing":null}|} in
  show (merge ~root ~page)
  = {|{"url":"https://x.dev/","budgets":{"cssKiB":20,"jsKiB":50},"tags":[1,2]}|}

let%test "every value keeps the file that supplied it" =
  let root = root () in
  let page = cfg "lfm.json" "{\n  \"budgets\": {\"cssKiB\": 10}\n}" in
  let m = merge ~root ~page in
  match (get m [ "budgets"; "cssKiB" ], get m [ "budgets"; "jsKiB" ]) with
  | Some a, Some b ->
      a.origin.file = "lfm.json" && a.origin.span.start.line = 2 && b.origin.file = "lfm-root.json"
  | _ -> false

let%test "a page value of another type replaces, the merge never fails" =
  let root = root () in
  let page = cfg "lfm.json" {|{"budgets":"none"}|} in
  match get (merge ~root ~page) [ "budgets" ] with
  | Some { value = String "none"; _ } -> true
  | _ -> false

let%test "flatten lists leaves with dotted paths" =
  let root = root () in
  List.map fst (flatten root) = [ "url"; "budgets.cssKiB"; "budgets.jsKiB"; "offers.a.sku"; "tags" ]

let%test "dotted keys resolve against the keys that exist, dots in keys included" =
  let c = cfg "lfm.json" {|{"rules":{"design.mono":"off"},"a":{"b":{"c":1}}}|} in
  (match find c "rules.design.mono" with Some { value = String "off"; _ } -> true | _ -> false)
  && (match find c "a.b.c" with Some { value = Int 1; _ } -> true | _ -> false)
  && find c "a.x" = None
  && find c "rules.design" = None
  && find c "a." = None

let%test "a page's nulls go at any depth, merged or not" =
  let root = cfg "lfm-root.json" {|{"a":1}|} in
  let page = cfg "lfm.json" {|{"a":{"b":null,"c":2},"hero":{"alt":null,"src":"x"}}|} in
  show (merge ~root ~page) = {|{"a":{"c":2},"hero":{"src":"x"}}|}
