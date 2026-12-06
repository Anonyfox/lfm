(* HTML5 parsing of pages lfm did not build (6.5), through html5ever (native/rust/src/html5.rs):
   bytes decoded as browsers decode them, parsed as browsers parse them, read back into lfm's own
   tree with every element's line beside it. Many documents in one call, in parallel. *)
open Engine
module H = Lfm_html.Html

type input = { bytes : string; charset : string option }
type quirks = No_quirks | Limited_quirks | Quirks

type doc = {
  nodes : H.node list;
  encoding : string;
  malformed : bool;
  quirks : quirks;
  errors : (int * string) list;
  error_count : int;
}

(* A doctype as browsers serialise it, without its angle brackets. *)
let doctype name public system =
  let q s = " \"" ^ s ^ "\"" in
  String.concat ""
    [
      "DOCTYPE";
      (if name = "" then "" else " " ^ name);
      (if public <> "" then " PUBLIC" ^ q public else if system <> "" then " SYSTEM" else "");
      (if system <> "" then q system else "");
    ]

(* The stream, strictly: every length checked against what is left, every count against what it
   can hold, the element count against the header. Nesting is bounded by the parser (512). *)
let read_tree s ~elements =
  let n = String.length s in
  let pos = ref 0 in
  let seen = ref 0 in
  let byte () =
    if !pos >= n then malformed "the tree ends inside a node";
    let c = Char.code s.[!pos] in
    incr pos;
    c
  in
  let u32 () =
    if n - !pos < 4 then malformed "the tree ends inside a number";
    let v = Int32.to_int (String.get_int32_le s !pos) land 0xFFFF_FFFF in
    pos := !pos + 4;
    v
  in
  let str () =
    let len = u32 () in
    if len > n - !pos then malformed "a string runs past the tree's end";
    let r = String.sub s !pos len in
    pos := !pos + len;
    r
  in
  (* Children up to their parent's end mark; at the top, up to the end of the stream. *)
  let rec nodes ~top acc =
    if !pos >= n then if top then List.rev acc else malformed "an element is never closed"
    else
      match byte () with
      | 1 -> nodes ~top (element () :: acc)
      | 2 -> if top then malformed "an end mark without an element" else List.rev acc
      | 3 -> nodes ~top (H.Text (H.escape_text (str ())) :: acc)
      | 4 -> nodes ~top (H.Raw (str ()) :: acc)
      | 5 -> nodes ~top (H.Comment (str ()) :: acc)
      | 6 ->
          let name = str () in
          let public = str () in
          let system = str () in
          nodes ~top (H.Doctype (doctype name public system) :: acc)
      | t -> malformed (Printf.sprintf "a node of unknown kind %d" t)
  and element () =
    let ns = byte () in
    let line = u32 () in
    let name = str () in
    let count = u32 () in
    (* Each attribute takes at least its two lengths. *)
    if count > (n - !pos) / 8 then malformed "more attributes than the tree holds";
    let rec attrs acc i =
      if i = 0 then List.rev acc
      else
        let k = str () in
        let v = str () in
        attrs ((k, Some (H.escape_text v)) :: acc) (i - 1)
    in
    let attrs = attrs [] count in
    if !seen >= elements then malformed "more elements than the header says";
    incr seen;
    let children = nodes ~top:false [] in
    (* An SVG or MathML element without content is written self-closing, as it was parsed. *)
    H.Element
      { name; attrs; children; self_closing = ns <> 0 && children = []; at = { file = ""; line } }
  in
  let tree = nodes ~top:true [] in
  if !seen <> elements then malformed "fewer elements than the header says";
  tree

let quirks_of = function
  | "no" -> No_quirks
  | "limited" -> Limited_quirks
  | "quirks" -> Quirks
  | q -> malformed ("unknown quirks mode " ^ q)

(* The engine call: every document in one request, each answer's stream copied out with its header
   fields; no tree is read yet. *)
let answers docs =
  let size = List.fold_left (fun n (_, d) -> n + String.length d.bytes) 0 docs in
  let w = Frame.writer ~size () in
  let request =
    Frame.encode w
      (`Assoc
         [
           ( "docs",
             `List
               (List.map
                  (fun (_, d) ->
                    `Assoc
                      [
                        ("code_blob", Frame.blob w d.bytes);
                        ("charset", match d.charset with Some c -> `String c | None -> `Null);
                      ])
                  docs) );
         ])
  in
  call "the HTML parser" html5_parse request (fun v blob ->
      paired "docs" docs (list "docs" v)
      |> List.map (fun ((k, _), x) ->
          ( k,
            match opt_str "error" x with
            | Some e -> Error e
            | None ->
                Ok
                  ( blob x "tree_blob",
                    int "elements" x,
                    {
                      nodes = [];
                      encoding = str "encoding" x;
                      malformed = bool "malformed" x;
                      quirks = quirks_of (str "quirks" x);
                      errors = List.map (fun e -> (int "line" e, str "message" e)) (list "errors" x);
                      error_count = int "error_count" x;
                    } ) )))

(* Each answer's tree, read on [par]. *)
let trees par =
  Lfm_par.map par (fun (k, r) ->
      ( k,
        Result.bind r (fun (tree, elements, doc) ->
            match read_tree tree ~elements with
            | nodes -> Ok { doc with nodes }
            | exception Malformed what ->
                Error ("the HTML parser answered a malformed tree: " ^ what)) ))

let parse ?(par = Lfm_par.sequential) (docs : ('k * input) list) =
  if docs = [] then Ok [] else Result.map (trees par) (answers docs)

(* ── Tests: through the real archive ── *)

(* Each element's line, in pre-order. *)
let%fixture lines nodes =
  let rec go acc = function
    | [] -> acc
    | H.Element { at; children; _ } :: rest -> go (go (at.line :: acc) children) rest
    | H.Origin (_, kids) :: rest -> go (go acc kids) rest
    | _ :: rest -> go acc rest
  in
  List.rev (go [] nodes)

let%fixture page ?charset s =
  match parse [ ((), { bytes = s; charset }) ] with
  | Ok [ ((), Ok d) ] -> d
  | Ok [ ((), Error e) ] | Error e -> failwith e
  | Ok _ -> failwith "shape"

let%test "a page parses into lfm's tree, escaped as lfm's own pages are" =
  let d = page "<!DOCTYPE html><title>A &amp; B</title><p class=\"x y\" hidden>1 < 2<br>" in
  H.to_string d.nodes
  = {|<!DOCTYPE html><html><head><title>A &amp; B</title></head><body><p class="x y" hidden="">1 &lt; 2<br></p></body></html>|}
  && d.quirks = No_quirks && d.encoding = "UTF-8" && (not d.malformed)
  && List.length (lines d.nodes) = 6

let%test "a doctype keeps its public and system identifiers, as browsers serialise them" =
  let dt s = match (page s).nodes with H.Doctype d :: _ -> d | _ -> "(none)" in
  dt "<!doctype html>" = "DOCTYPE html"
  && dt
       {|<!DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">|}
     = {|DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd"|}
  && dt {|<!DOCTYPE html SYSTEM "about:legacy-compat">|}
     = {|DOCTYPE html SYSTEM "about:legacy-compat"|}
  && dt "<p>" = "(none)"

let%test "raw text, foreign content, templates and comments come through as written" =
  let d =
    page
      {|<body><script>if (a < b) x()</script><svg viewBox="0 0 1 1"><path d="M0"/></svg><template><i>t</i></template><!-- c -->|}
  in
  H.to_string d.nodes
  = {|<html><head></head><body><script>if (a < b) x()</script><svg viewBox="0 0 1 1"><path d="M0"/></svg><template><i>t</i></template><!-- c --></body></html>|}
  && d.quirks = Quirks

let%test "an empty attribute is there and empty: alt=\"\" is not a missing alt" =
  match (page {|<body><img src="a.png" alt="">|}).nodes with
  | [ H.Element { children = [ _; H.Element { children = [ H.Element { attrs; _ } ]; _ } ]; _ } ] ->
      H.Attr.get attrs "alt" = Some "" && H.Attr.mem attrs "src"
  | _ -> false

let%test "elements carry their lines; errors theirs, counted beyond those kept" =
  let d = page "<!DOCTYPE html>\n<p>\n<div>\n</span>" in
  (* html, head and body are implied by the <p>, and take its line. *)
  lines d.nodes = [ 2; 2; 2; 2; 3 ]
  && List.exists (fun (l, _) -> l = 4) d.errors
  && d.error_count >= List.length d.errors

let%test "the transport's charset decides before the page's meta; invalid bytes are marked" =
  let latin = page ~charset:"windows-1252" "<meta charset=utf-8><p>caf\xe9" in
  let bad = page "<p>caf\xe9" in
  latin.encoding = "windows-1252"
  && Lfm_base.Text.contains (H.to_string latin.nodes) "caf\xc3\xa9"
  && (not latin.malformed) && bad.malformed

let%test "many documents in one call, each answered in its place [budget 100ms: 200 pages]" =
  let docs = List.init 200 (fun i -> (i, { bytes = Printf.sprintf "<p>%d" i; charset = None })) in
  match parse docs with
  | Ok answers ->
      List.for_all
        (fun (i, r) ->
          match r with
          | Ok d -> Lfm_base.Text.contains (H.to_string d.nodes) (Printf.sprintf "<p>%d</p>" i)
          | Error _ -> false)
        answers
      && List.map fst answers = List.init 200 Fun.id
  | Error _ -> false

let%test "a damaged stream is an error, never an exception or a half tree" =
  let fails s elements =
    match read_tree s ~elements with _ -> false | exception Malformed _ -> true
  in
  fails "\x01" 1
  && fails "\x01\x00\x01\x00\x00\x00\xff\xff\xff\xff" 1
  && fails "\x02" 0 && fails "\x09" 0
  && fails "\x01\x00\x01\x00\x00\x00\x01\x00\x00\x00p\xff\xff\xff\x7f" 1
  && fails "" 1
  && read_tree "" ~elements:0 = []

let%prop "any bytes parse into a tree that serialises, never a crash [budget 400ms: 200 inputs]" =
  Fennec_hunt_prop.forall ~count:200
    Fennec_hunt_prop.Gen.(oneof [ string; Lfm_testkit.template_gen ])
    (fun s ->
      match parse [ ((), { bytes = s; charset = None }) ] with
      | Ok [ ((), Ok d) ] -> String.length (H.to_string d.nodes) >= 0
      | _ -> false)

let%test
    "reading the trees on a pool gives what reading them in turn gives [budget 300ms: two pools]" =
  let docs =
    List.init 40 (fun i ->
        ( i,
          {
            bytes =
              Printf.sprintf "<ul>%s</ul>"
                (String.concat "" (List.init i (fun j -> Printf.sprintf "<li id=i%d>%d" j j)));
            charset = None;
          } ))
  in
  let strip =
    Result.map
      (List.map (fun (k, r) -> (k, Result.map (fun d -> (H.to_string d.nodes, lines d.nodes)) r)))
  in
  strip (parse docs) = Lfm_par.run ~domains:4 (fun par -> strip (parse ~par docs))

(* A page of 18 000 elements reads in about 10 ms on the development machine; the budget catches a
   step back by an order of magnitude, never noise. *)
let%test "a large page parses in milliseconds [budget 200ms: 18 000 elements, parsed twice]" =
  let page =
    String.concat ""
      (List.init 2000 (fun i ->
           Printf.sprintf
             "<section id=s%d><h2>Title %d</h2><p class=\"a b\">Some <b>bold</b> &amp; <a \
              href=\"/x/%d\">a link</a> text.</p><ul><li>one<li>two<li>three</ul></section>"
             i i i))
  in
  let once () =
    match parse [ ((), { bytes = page; charset = None }) ] with
    | Ok [ ((), Ok d) ] -> List.length (lines d.nodes)
    | _ -> 0
  in
  once () = 18_003 && once () = 18_003
