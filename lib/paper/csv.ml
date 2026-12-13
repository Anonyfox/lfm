type problem = { line : int; column : int; message : string }
type row = { line : int; cells : string array; at : (int * int) array }
type t = { header : string array; rows : row list }

(* One record as read: its fields, where each starts, and the line it starts on. *)
type record = { start : int; fields : (string * (int * int)) list }

let records s =
  let n = String.length s in
  let i = ref (if n >= 3 && String.sub s 0 3 = "\xef\xbb\xbf" then 3 else 0) in
  let line = ref 1 and col = ref 1 in
  let problems = ref [] in
  let problem (line, column) message = problems := { line; column; message } :: !problems in
  let step () =
    let c = s.[!i] in
    incr i;
    if c = '\n' then (
      incr line;
      col := 1)
    else if Char.code c land 0xC0 <> 0x80 then incr col
  in
  let pos () = (!line, !col) in
  let at_break () =
    !i < n && (s.[!i] = '\n' || (s.[!i] = '\r' && !i + 1 < n && s.[!i + 1] = '\n'))
  in
  let skip_break () =
    if s.[!i] = '\r' then step ();
    step ()
  in
  let out = ref [] in
  let stop = ref false in
  while (not !stop) && !i < n do
    if at_break () then (
      problem (pos ()) "a blank line: every line of a data file is a record";
      skip_break ())
    else begin
      let start = !line in
      let fields = ref [] in
      let more = ref true in
      while !more do
        let here = pos () in
        let b = Buffer.create 16 in
        if !i < n && s.[!i] = '"' then begin
          step ();
          let closed = ref false in
          while (not !closed) && !i < n do
            if s.[!i] = '"' then
              if !i + 1 < n && s.[!i + 1] = '"' then (
                Buffer.add_char b '"';
                step ();
                step ())
              else (
                step ();
                closed := true)
            else (
              Buffer.add_char b s.[!i];
              step ())
          done;
          if not !closed then (
            problem here "a quote opens this field and never closes";
            stop := true)
          else if !i < n && s.[!i] <> ',' && not (at_break ()) then begin
            problem (pos ()) "text follows the closing quote of a field";
            while !i < n && s.[!i] <> ',' && not (at_break ()) do
              Buffer.add_char b s.[!i];
              step ()
            done
          end
        end
        else begin
          let warned = ref false in
          while !i < n && s.[!i] <> ',' && not (at_break ()) do
            if s.[!i] = '"' && not !warned then (
              problem (pos ()) "a quote inside a field that does not start with one";
              warned := true);
            Buffer.add_char b s.[!i];
            step ()
          done
        end;
        fields := (Buffer.contents b, here) :: !fields;
        if !i < n && s.[!i] = ',' then step ()
        else (
          if at_break () then skip_break ();
          more := false)
      done;
      out := { start; fields = List.rev !fields } :: !out
    end
  done;
  (List.rev !out, List.rev !problems)

let parse s =
  let recs, problems = records s in
  match recs with
  | [] ->
      ( { header = [||]; rows = [] },
        problems @ [ { line = 1; column = 1; message = "the file has no header row" } ] )
  | head :: rest ->
      let extra = ref [] in
      let add line column message = extra := { line; column; message } :: !extra in
      let seen = Hashtbl.create 8 in
      List.iteri
        (fun k (name, (line, column)) ->
          if String.trim name = "" then
            add line column (Printf.sprintf "column %d of the header has no name" (k + 1))
          else if Hashtbl.mem seen name then
            add line column (Printf.sprintf "the header names \"%s\" twice" name)
          else Hashtbl.replace seen name ())
        head.fields;
      let header = Array.of_list (List.map fst head.fields) in
      let width = Array.length header in
      let rows =
        List.map
          (fun r ->
            let got = List.length r.fields in
            let fields = Array.of_list r.fields in
            if got <> width then begin
              let line, column =
                if got > width then snd fields.(width)
                else
                  let l, c = snd fields.(got - 1) in
                  (l, c + String.length (fst fields.(got - 1)))
              in
              add line column
                (Printf.sprintf "this record has %d field%s, the header %d" got
                   (if got = 1 then "" else "s")
                   width)
            end;
            let last = snd fields.(got - 1) in
            {
              line = r.start;
              cells = Array.init width (fun k -> if k < got then fst fields.(k) else "");
              at = Array.init width (fun k -> if k < got then snd fields.(k) else last);
            })
          rest
      in
      let all =
        List.stable_sort
          (fun (a : problem) (b : problem) -> compare (a.line, a.column) (b.line, b.column))
          (problems @ List.rev !extra)
      in
      ({ header; rows }, all)

let column t name =
  let r = ref None in
  Array.iteri (fun k h -> if !r = None && h = name then r := Some k) t.header;
  !r

let is_digit c = c >= '0' && c <= '9'

(* [digits s i]: the index after the digits from [i]. *)
let rec digits s i = if i < String.length s && is_digit s.[i] then digits s (i + 1) else i

let number raw =
  let s = String.trim raw in
  let n = String.length s in
  if n = 0 then None
  else
    let i = if s.[0] = '-' || s.[0] = '+' then 1 else 0 in
    let a = digits s i in
    let b, frac = if a < n && s.[a] = '.' then (digits s (a + 1), a + 1) else (a, a) in
    let mantissa = a - i + (b - frac) in
    let e =
      if b < n && (s.[b] = 'e' || s.[b] = 'E') then
        let j = if b + 1 < n && (s.[b + 1] = '-' || s.[b + 1] = '+') then b + 2 else b + 1 in
        let k = digits s j in
        if k = j then -1 else k
      else b
    in
    if mantissa = 0 || e <> n then None
    else match float_of_string_opt s with Some f when Float.is_finite f -> Some f | _ -> None

type kind = Numeric | Text | Blank

let filled c = String.trim c <> ""

let kind t k =
  let cells = List.filter filled (List.map (fun r -> r.cells.(k)) t.rows) in
  if cells = [] then Blank
  else if List.for_all (fun c -> number c <> None) cells then Numeric
  else Text

(* "1,5" and "-0,25": what a decimal comma looks like, where a point belongs. *)
let decimal_comma s =
  let s = String.trim s in
  match String.index_opt s ',' with
  | Some k when String.rindex s ',' = k ->
      number (String.sub s 0 k ^ "." ^ String.sub s (k + 1) (String.length s - k - 1)) <> None
  | _ -> false

let numbers t k =
  let name = if k < Array.length t.header then t.header.(k) else "" in
  List.fold_right
    (fun r (ok, bad) ->
      let c = r.cells.(k) in
      if not (filled c) then (ok, bad)
      else
        match number c with
        | Some f -> ((r.line, f) :: ok, bad)
        | None ->
            let line, column = r.at.(k) in
            let message =
              if decimal_comma c then
                Printf.sprintf
                  "\"%s\" in column \"%s\" writes its decimals after a comma; data files use a \
                   point (%s)"
                  c name
                  (String.map (fun ch -> if ch = ',' then '.' else ch) (String.trim c))
              else Printf.sprintf "\"%s\" in column \"%s\" is not a number" c name
            in
            (ok, { line; column; message } :: bad))
    t.rows ([], [])

let quote f =
  if String.exists (fun c -> c = ',' || c = '"' || c = '\n' || c = '\r') f then
    "\"" ^ String.concat "\"\"" (String.split_on_char '"' f) ^ "\""
  else f

let write recs =
  String.concat ""
    (List.map (fun r -> String.concat "," (Array.to_list (Array.map quote r)) ^ "\r\n") recs)

(* ── Tests ── *)

let%test "quotes, embedded commas, line breaks and doubled quotes read back as written" =
  let t, ps =
    parse "name,note,v\r\na,\"x, y\",1\r\n\"b\",\"two\nlines\",2.5\nc,\"say \"\"hi\"\"\",-3e-2\n"
  in
  ps = []
  && t.header = [| "name"; "note"; "v" |]
  && List.map (fun r -> r.cells) t.rows
     = [ [| "a"; "x, y"; "1" |]; [| "b"; "two\nlines"; "2.5" |]; [| "c"; "say \"hi\""; "-3e-2" |] ]
  && List.map (fun (r : row) -> r.line) t.rows = [ 2; 3; 5 ]
  && kind t 2 = Numeric
  && kind t 0 = Text

let%test "a byte-order mark is skipped and the last line break is optional" =
  let t, ps = parse "\xef\xbb\xbfa,b\n1,2" in
  ps = [] && t.header = [| "a"; "b" |] && List.map (fun r -> r.cells) t.rows = [ [| "1"; "2" |] ]

let%test "each malformed record is reported at its line and column" =
  let _, ps = parse "a,b\n1,2,3\nx\"y,2\n\"q\"z,1\n\n4\n" in
  List.map (fun (p : problem) -> (p.line, p.column)) ps = [ (2, 5); (3, 2); (4, 4); (5, 1); (6, 2) ]

let%test "an unclosed quote stops the reading where it opens" =
  let t, ps = parse "a,b\n1,\"open\n2,3\n" in
  List.length t.rows = 1 && List.map (fun (p : problem) -> (p.line, p.column)) ps = [ (2, 3) ]

let%test "the header needs a name for every column, each once" =
  let _, ps = parse "a,,a\n1,2,3\n" in
  List.map (fun (p : problem) -> (p.line, p.column)) ps = [ (1, 3); (1, 4) ] && List.length ps = 2

let%test "an empty file has no header" =
  match parse "" with { header = [||]; _ }, [ ({ line = 1; _ } : problem) ] -> true | _ -> false

let%test "data numbers use the point; a decimal comma is named as such" =
  number "1.5" = Some 1.5
  && number " -2 " = Some (-2.)
  && number ".5" = Some 0.5
  && number "3e-4" = Some 3e-4
  && number "1," = None
  && number "nan" = None
  && number "inf" = None
  && number "1e" = None
  && number "." = None
  && number "0x10" = None
  &&
  let t, _ = parse "x,y\n1,\"1,5\"\n2,\n3,n/a\n" in
  match numbers t 1 with
  | [], [ (a : problem); b ] ->
      a.line = 2 && a.column = 3
      && Lfm_base.Text.contains a.message "(1.5)"
      && b.line = 4
      && kind t 1 = Text
  | _ -> false

let%prop "reading never raises and reports within the file [budget 200ms: 300 texts]" =
 fun (s : string) ->
  let t, ps = parse s in
  let lines = 1 + List.length (String.split_on_char '\n' s) in
  List.for_all (fun (p : problem) -> p.line >= 1 && p.line <= lines && p.column >= 1) ps
  && List.for_all (fun r -> Array.length r.cells = Array.length t.header) t.rows

let%prop "written records read back as they were [budget 200ms: 300 tables]" =
  let open Fennec_hunt_prop in
  let field =
    Gen.(
      string_size
        ~gen:(oneof_list [ 'a'; 'b'; ','; '"'; '\n'; '\r'; ' '; '1'; '.' ])
        (int_range 0 8))
  in
  forall ~count:300
    ~print:Print.(list (pair string string))
    Gen.(list_size (int_range 0 12) (pair field field))
    (fun rows ->
      let recs = [| "h1"; "h2" |] :: List.map (fun (a, b) -> [| a; b |]) rows in
      let t, ps = parse (write recs) in
      ps = [] && List.map (fun r -> r.cells) t.rows = List.tl recs)
