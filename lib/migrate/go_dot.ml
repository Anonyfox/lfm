open Jinja_tree
open Translate_scope

(* ── Values ── *)

(* Where lfm migrate puts Go's external urls in the new config: lfm prints an external link only
   from the config (links.declared). A URL on the site itself is written in as its path. *)
let external_key = "externalLinks"

let is_external u =
  String.starts_with ~prefix:"https://" u || String.starts_with ~prefix:"http://" u

let url_ex k u = if is_external u then A (A (V "page", external_key), k) else S u

let fold_url st line k rest =
  match List.assoc_opt k st.pg.urls with
  | Some u when rest = [] -> url_ex k u
  | Some _ ->
      refuse line
        (Printf.sprintf "urls.%s is read below its value (urls.%s.%s)." k k (String.concat "." rest))
        "Read the URL itself."
  | None when rest = [] ->
      (* Go read a URL the page does not have as empty: in a condition, false. *)
      Null
  | None ->
      refuse line
        (Printf.sprintf "urls.%s is read, and the page's urls have no %s." k k)
        "Add the URL to urls in the Go lfm.json or remove the reference."

let rec mentions v = function
  | V w -> v = w
  | A (e, _) | Not e | Defined e | Flt (e, _, []) -> mentions v e
  | I (a, b) | Bin (_, a, b) -> mentions v a || mentions v b
  | Sl (e, a, b) ->
      mentions v e
      || Option.fold ~none:false ~some:(mentions v) a
      || Option.fold ~none:false ~some:(mentions v) b
  | Cond (a, b, c) -> mentions v a || mentions v b || mentions v c
  | Flt (e, _, args) -> mentions v e || List.exists (mentions v) args
  | M kvs | Call (_, kvs) -> List.exists (fun (_, e) -> mentions v e) kvs
  | Fn (_, args, kw) -> List.exists (mentions v) args || List.exists (fun (_, e) -> mentions v e) kw
  | S _ | N _ | B _ | Null -> false

let url_var k = component_name k ^ "_url"

(* A component input's variable: its field's name, unless that is one of lfm's or Jinja's own. *)
let input_var n =
  if List.mem n reserved then n ^ "_data" else if not (is_ident n) then component_name n else n

(* urls read by a key from the data ([index $.urls .key]): a map of the URLs whose keys the page's
   data names, which is every key such a lookup can take. *)
(* The page's urls as one value, for a key computed in the template (index $.urls .key). Its
   entries are narrowed where the key is read (index). *)
let urls_map st = M (List.map (fun (k, u) -> (k, url_ex k u)) st.pg.urls)
let generators = [ "calendar"; "bingo"; "wordsearch"; "sudoku"; "maze" ]

let rec generated st = function
  | Fn (f, _, _) -> List.mem f generators
  | V v -> Hashtbl.mem st.generated v
  | A (e, _) | I (e, _) | Sl (e, _, _) | Flt (e, _, _) -> generated st e
  | _ -> false

let chain st e fs =
  List.fold_left (fun e f -> A (e, if generated st e then field_name f else f)) e fs

let mark st name e = if st.pg.printable && generated st e then Hashtbl.replace st.generated name ()

let rec resolve st env line (d : dotv) fs =
  let page_fields base = function
    | "data" :: k :: rest -> chain st (A (base, k)) rest
    | [ "data" ] -> refuse line "The whole of .data is read." "Read its fields one by one."
    | "urls" :: k :: rest -> url_read st env line k rest
    | [ "urls" ] -> urls_map st
    | fs -> chain st base fs
  in
  match d with
  | Page -> page_fields (V "page") fs
  | Page_as e -> page_fields e fs
  | Inputs { fold; pages } -> (
      let input n rest =
        let v = input_var n in
        let e =
          if List.mem n pages then resolve st env line (Page_as (V v)) rest else chain st (V v) rest
        in
        (* An input that holds the page may fold away entirely (urls): then it is no input. *)
        (if mentions v e then
           match env.cs with
           | Some cs -> if not (List.mem n cs.inputs) then cs.inputs <- cs.inputs @ [ n ]
           | None -> ());
        e
      in
      match fs with
      | "data" :: k :: rest when fold -> input k rest
      | "urls" :: k :: rest when fold -> url_read st env line k rest
      | [ "urls" ] when fold -> urls_map st
      | n :: rest -> input n rest
      | [] -> whole st env line d)
  | Print -> (
      match fs with
      | "Edition" :: rest -> edition st line (V "edition") rest
      | "Data" :: rest -> chain st (V "data") rest
      | [ "Name" ] -> A (V "printable", "name")
      | [ "Version" ] -> A (V "printable", "version")
      | [ "Language" ] -> A (V "page", "language")
      | [ "Shop" ] -> A (V "printable", "seller")
      | "Parts" :: _ ->
          refuse line
            "The printable's .Parts (the Contents of its concept, which is gone) has no \
             counterpart: parts are read from the pages' data-part."
            "Count them with <span class=\"part-count\"></span>, or write the parts into the \
             template."
      | "Promise" :: _ ->
          refuse line
            "The printable's .Promise (the Promise of its concept, which is gone) has no \
             counterpart."
            "Write the promise into the template as text."
      | f :: _ ->
          refuse line
            (Printf.sprintf "The printable's .%s has no counterpart." f)
            "Write it in the template, or read it from the page's config."
      | [] -> refuse line "The printable's whole view is read." "Read its fields.")
  | Ex e -> chain st e fs
  | Dict kvs -> (
      match fs with
      | n :: rest -> (
          match List.assoc_opt n kvs with
          | Some dv -> if rest = [] then whole st env line dv else resolve st env line dv rest
          | None ->
              refuse line
                (Printf.sprintf "The dict passed here has no %s." n)
                "Pass the value in the dict, or read what it holds.")
      | [] -> whole st env line d)

and edition _st line e = function
  | [] -> e
  | [ "Key" ] -> A (e, "key")
  | [ "Label" ] -> A (e, "label")
  | "Size" :: rest -> List.fold_left (fun e f -> A (e, field_name f)) (A (e, "paper")) rest
  | f :: _ ->
      refuse line
        (Printf.sprintf ".Edition.%s has no counterpart." f)
        "Test the axis by name: edition.ink == \"ink-saver\"."

(* A URL read: in a page, the URL itself; in a component, an input the call passes, so one component
   serves pages whose URLs differ. *)
and url_read st env line k rest =
  if not env.component then fold_url st line k rest
  else begin
    if rest <> [] then ignore (fold_url st line k rest);
    if not (List.mem_assoc k st.pg.urls) then ignore (fold_url st line k []);
    (match env.cs with
    | Some cs ->
        if not (List.mem ("urls." ^ k) cs.inputs) then cs.inputs <- cs.inputs @ [ "urls." ^ k ]
    | None -> ());
    V (url_var k)
  end

and whole st env line = function
  | Page -> V "page"
  | Page_as e -> e
  | Print -> refuse line "The printable's whole view is passed." "Pass the values it needs."
  | Ex e -> e
  | Dict kvs -> M (List.map (fun (k, dv) -> (k, whole st env line dv)) kvs)
  | Inputs _ ->
      refuse line "A partial passes or reads its whole dot, which holds the page's fields."
        "Pass the values the partial reads with dict."
