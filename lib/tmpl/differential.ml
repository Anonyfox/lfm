(* Language only. Keep the template's text verbatim, including HTML, and
   send the real evaluator its ordinary control-flow nodes. Structure and
   context escaping have independent tests. *)
let%fixture rec plain nodes =
  let branch (cond, body) = (cond, plain body) in
  List.map
    (fun (node : Ast.node) : Structure.node ->
      match node with
      | Text (s, l) | Verbatim (s, l) -> Text (s, l)
      | Print e -> Print e
      | If { branches; else_; loc } ->
          If { branches = List.map branch branches; else_ = Option.map plain else_; loc }
      | For { targets; iter; body; empty; loc } ->
          For
            {
              targets;
              iter;
              body = plain body;
              empty = Option.map plain empty;
              uses_loop = true;
              loc;
            }
      | Set { name; value; loc } -> Set { name; value; loc }
      | Call_block { name; kwargs; body; loc } ->
          Call_block { name; kwargs; body = plain body; loc })
    nodes

(* Use the same JSON bytes in both engines, including the distinction
   between integers and integral floats, and the sign of negative zero. *)
let%fixture context =
  {|{"page":{"x":" a<&/é🙂 ","title":"Tom & <Jerry>","price":990,"ratio":8.0,"zero":-0.0,"flag":true,"optional":null,"labels":{"z":"one","a":"two"},"language":"en","url":"https://example.test/","description":"Example","tags":["b","a"],"hero":{"alt":"A hero","src":"h.webp"},"posts":[{"t":"x","draft":true},{"t":"y","draft":false}]},"site":{"name":"Site","pages":[]},"xs":[1,-2,0.5],"x":"hello","y":"world"}|}

let%fixture alternate =
  {|{"page":{"x":"Z\n\u0000\f\b'","title":"Straße","price":3,"ratio":-2.125,"zero":0.0,"flag":false,"optional":"yes","labels":{},"tags":["z"],"posts":[{"t":"b","draft":true},{"t":"A","draft":true}]},"site":{"name":"サイト","pages":[]},"xs":[],"x":"ada","y":"world"}|}

let%fixture rec value : Lfm_base.Json.t -> Value.t = function
  | `String s -> Str s
  | `Float x -> Float x
  | `Int i -> Int i
  | `Bool b -> Bool b
  | `Null -> None_
  | `List xs -> List (List.map value xs)
  | `Assoc xs -> Map (List.map (fun (k, v) -> (k, value v)) xs)

(* Model the two components used by the renderer's site fixtures as Jinja
   macros. Both sides execute the same bodies, including the caller slot. *)
let%fixture components () =
  let definitions =
    [
      ("pill", "label", false, "<b>{{ label | upper }}</b>");
      ("card", "title", true, "<a>{{ title }}{{ caller() }}</a>{{ site.name }}");
    ]
  in
  List.split
    (List.map
       (fun (name, arg, uses_caller, body) ->
         let file = name ^ ".html" in
         let template = Result.get_ok (Parser.parse ~file body) in
         ( { Component.name; inputs = [ arg ]; uses_caller; file; nodes = plain template.nodes },
           "{% macro " ^ name ^ "(" ^ arg ^ ") %}" ^ body ^ "{% endmacro %}" ))
       definitions)

(* Every request is streamed by a writer domain while the answers are read in order: one round
   trip per template would make the test wait on the scheduler, not on either engine. *)
let%fixture oracle macros requests =
  let open Lfm_base in
  let exe = "../../test/tmpl/minijinja" in
  let ic, oc = Unix.open_process_args exe [| exe |] in
  let prefix = String.concat "" macros in
  let writer =
    Domain.spawn (fun () ->
        List.iter
          (fun (context, src) ->
            Printf.fprintf oc "[%s,%s]\n" (Json.to_string (`String (prefix ^ src))) context)
          requests;
        flush oc)
  in
  let answers =
    Fun.protect ~finally:(fun () -> Domain.join writer) @@ fun () ->
    List.map
      (fun _ ->
        match Json.of_string (input_line ic) with
        | Ok (`Assoc [ ("output", `String text) ]) -> Ok text
        | Ok (`Assoc [ ("error", `String error) ]) -> Error error
        | _ -> failwith "Malformed MiniJinja response")
      requests
  in
  if Unix.close_process (ic, oc) <> Unix.WEXITED 0 then
    failwith "MiniJinja oracle exited unsuccessfully";
  answers

(* https://github.com/tategakibunko/jingoo/issues/144 through 152.
   Lock acceptance as well as output, so rejecting valid cases cannot
   turn a language regression green. *)
let%fixture regressions =
  [
    (144, true, "a\012{{- 1\012+ 2 -}}\012b");
    (144, true, "{{ x\012}}");
    (144, true, "{{3-}}\012\n\n\012");
    (145, true, {|\{literal\} \{{ "x" }}|});
    (146, false, "{{ 1 or 2 }}");
    (146, false, "{{ 0 and 2 }}");
    (146, true, "{% if 0 or 'yes' %}yes{% endif %}");
    (147, false, "{{ [] }}");
    (147, false, "{{ () }}");
    (147, false, "{{ page.labels }}");
    (147, false, "{{ none }}");
    (148, false, "{{ 4 / 2 }}");
    (148, false, "{{ 1 / 2 }}");
    (148, false, "{{ 2 ** 3 }}");
    (148, false, "{{ 0 ** 2 }}");
    (148, true, "{{ 0.0 }} {{ 8.0 }} {{ -0.0 }}");
    (149, true, "{{ 'a' ~ 'b' }}");
    (149, true, "{{ 'x' ~ 42 ~ '!' }}");
    (150, false, "{{ 1234567890123456789012345678901234567890 }}");
    (151, false, {|{{ "\q" }}|});
    (152, false, "{{ 1() }}");
    (152, false, "{{ 1 + x }}");
    (152, false, "{{ 'x' if 1 < page.labels else 'y' }}");
    (152, false, "{{ 'x' if 1 in x else 'y' }}");
    (152, false, "{{ -true }}");
    (152, true, "{{ 'x' if 1 == '1' else 'y' }}");
  ]

let%fixture accepted =
  [
    "{{ 0.00000001 }} {{ 10000000000000000.0 }}";
    "{{ [8.0, -0.0, 0.00000001] | tojson }}";
    "{{ 'yes' if true == 1 and false == 0.0 else 'no' }}";
    "{{ 'İΣΟΣ' | lower }}";
    "{{ 'ﬃß' | upper }}";
    "a {{- 1 -}}　b";
    "{{ 'a' if page.price is eq(990) else 'b' }}";
    "{{ [1,2,3][-2:] | join(',') }}";
    "{{ 'abc' | replace('', '!') }}";
    "{% for x in [] %}no{% else %}yes{% endfor %}";
    "{{ page.posts | selectattr('missing','defined') | length }}";
    "{% for i in [1,2] %}{% for j in [3,4] %}{{ loop.index }}{% endfor %}{{ loop.index }}{% endfor \
     %}";
    "{{ 1+2*3 }}{{ 3*2+1 }}";
    "{% raw %} {{x}} {% endraw %}";
    "{% raw -%} {{x}} {%- endraw %}";
    "{{ -7 % 3 }}";
    "{{ page.title }}";
    "{{ page.labels | tojson }}";
    "{{ ['ä','Ä','b'] | sort(case_sensitive=true) | join }}";
  ]

let%fixture run ~render =
  let open Lfm_base in
  let components, macros = components () in
  let inputs context =
    match value (Result.get_ok (Json.of_string context)) with
    | Map m -> (context, m)
    | _ -> assert false
  in
  let first = inputs context and second = inputs alternate in
  let corpus : (string * string) list =
    Marshal.from_string (Lfm_base.Fs.read_exn "../../test/tmpl/corpus.bin") 0
  in
  let rand = Random.State.make [| 0x5eed; 24 |] in
  let generated = QCheck2.Gen.generate ~rand ~n:4096 Lfm_testkit.template_gen in
  let failures = ref 0 and rendered = ref 0 in
  (* An lfm rejection is a subset boundary. Every such boundary, including
     syntactically valid Jinja, requires a location and a fix. For any
     acceptance, even a MiniJinja error is a test failure. *)
  let check (expect, (context, globals), file, src) reference =
    let actual =
      Result.bind (Parser.parse ~file src) (fun tree ->
          let ns = plain tree.nodes in
          let page = List.assoc "page" globals
          and site = Check.shape_of (List.assoc "site" globals) in
          match Check.page ~globals ~file ~page ~site ~components ns with
          | d :: _ -> Error d
          | [] -> render ~file ~globals ~components ns)
    in
    let fail why =
      incr failures;
      if !failures <= 5 then Printf.eprintf "%s %S with %s: %s\n%!" file src context why
    in
    match actual with
    | Ok out -> (
        incr rendered;
        if expect = Some false then fail "unexpected acceptance";
        match reference with
        | Ok expected when expected = out -> ()
        | Ok expected -> fail (Printf.sprintf "lfm %S, MiniJinja %S" out expected)
        | Error why -> fail ("MiniJinja rejected: " ^ why))
    | Error (d : Diagnostic.t) -> (
        if expect = Some true then fail d.message;
        match d.location with
        | Some { at = Some { line; column }; _ }
          when line > 0 && column > 0 && String.trim d.fix <> "" ->
            ()
        | _ -> fail ("unpositioned rejection: " ^ d.message))
  in
  let job ?expect context file src = (expect, context, file, src) in
  let fixed =
    List.map (fun (n, expect, s) -> job ~expect first ("jingoo#" ^ string_of_int n) s) regressions
    @ List.map (job ~expect:true first "edge") accepted
    @ List.concat_map
        (fun block ->
          [ job ~expect:true first "block" block; job ~expect:true second "block" block ])
        Lfm_testkit.template_blocks
    @ List.concat_map (fun (file, src) -> [ job first file src; job second file src ]) corpus
  in
  let seeded =
    List.mapi
      (fun i src -> job (if i mod 2 = 0 then first else second) (Printf.sprintf "seed#%d" i) src)
      generated
  in
  let jobs = fixed @ seeded in
  let answers = oracle macros (List.map (fun (_, (context, _), _, src) -> (context, src)) jobs) in
  let before = ref 0 and boundary = List.length fixed in
  List.iteri
    (fun i (j, answer) ->
      if i = boundary then before := !rendered;
      check j answer)
    (List.combine jobs answers);
  let before = !before in
  Printf.eprintf
    "MiniJinja: corpus %d x 2 regressions %d edges %d blocks %d x 2 generated %d rendered %d \
     (generated %d) failed %d\n\
     %!"
    (List.length corpus) (List.length regressions) (List.length accepted)
    (List.length Lfm_testkit.template_blocks)
    (List.length generated) !rendered (!rendered - before) !failures;
  !failures = 0 && !rendered - before > 2000 && List.length corpus > 500
