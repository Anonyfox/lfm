open Lfm_base
module C = Lfm_concept.Concept

type tab = { key : string; job : string; line : int }

type t = {
  name : string;
  buyer : string;
  promise : string;
  tabs : tab list;
  tabs_line : int;
  accent : string;
}

let file = "concept.md"

let specs =
  [
    { C.name = "Buyer"; optional = false };
    { name = "Promise"; optional = false };
    { name = "Tabs"; optional = false };
    { name = "Look"; optional = false };
    { name = "Changelog"; optional = true };
  ]

let columns = [ "Tab"; "Job" ]

let hex s =
  String.length s = 7
  && s.[0] = '#'
  && String.for_all
       (function '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true | _ -> false)
       (String.sub s 1 6)

let read text =
  let out = ref [] in
  let add line message fix = out := (max 1 line, message, fix) :: !out in
  let doc, problems, last =
    C.parse_format ~heading:"# Spreadsheet: " ~what:"<product name>" ~specs ~file text
  in
  List.iter (fun (p : Lfm_research.Md.problem) -> add p.line p.message p.hint) problems;
  List.iter
    (fun (s : C.spec) ->
      if (not s.optional) && C.find doc s.name = None then
        add last
          ("Missing section " ^ s.name ^ ".")
          "Write every section; the sheets are built from it.")
    specs;
  let section name =
    match C.find doc name with
    | None -> ""
    | Some s ->
        String.concat " "
          (List.filter_map
             (fun (l : C.line) ->
               let t = String.trim l.text in
               if String.starts_with ~prefix:"-" t then None else Some t)
             s.lines)
  in
  (match C.find doc "Buyer" with
  | Some s
    when not
           (List.exists
              (fun (l : C.line) ->
                let t = String.lowercase_ascii (String.trim l.text) in
                let t =
                  let i = ref 0 in
                  while !i < String.length t && (t.[!i] = '-' || t.[!i] = '*' || t.[!i] = ' ') do
                    incr i
                  done;
                  String.sub t !i (String.length t - !i)
                in
                String.starts_with ~prefix:"not for:" t)
              s.lines) ->
      add s.line "Buyer has no \"Not for:\" line."
        "Say who this template is not for; it keeps the tabs few and the listing honest."
  | _ -> ());
  let tabs, tabs_line =
    match C.find doc "Tabs" with
    | None -> ([], 1)
    | Some s ->
        let rows, header = C.table s columns in
        if not header then
          add s.line
            ("Tabs needs a table with the columns " ^ String.concat " | " columns ^ ".")
            "Plan every sheet as one row: its key in workbook.json and what the buyer does there.";
        ( List.filter_map
            (fun (row : C.row) ->
              match row.cells with
              | [ tab; job ] ->
                  let key =
                    let t = String.trim tab in
                    let n = String.length t in
                    if n >= 2 && t.[0] = '`' && t.[n - 1] = '`' then String.sub t 1 (n - 2) else t
                  in
                  let job = String.trim job in
                  if List.length (Text.words job) < 3 then
                    add row.rn
                      (Printf.sprintf "Tab %s has no job." (Text.quote key))
                      "Say what the buyer does on this sheet.";
                  Some { key; job; line = row.rn }
              | cells ->
                  add row.rn
                    (Printf.sprintf "Tabs row has %d cells; the table has %d columns."
                       (List.length cells) (List.length columns))
                    "Fill Tab and Job.";
                  None)
            rows,
          s.line )
  in
  let accent =
    match C.find doc "Look" with
    | None -> ""
    | Some s ->
        let a = match C.field s "Accent" with Some (v, _) -> String.trim v | None -> "" in
        if hex a then a
        else (
          add s.line
            (Printf.sprintf "Look has no valid \"Accent:\" color (got %s)." (Text.quote a))
            "Give the accent as #rrggbb: headers and titles take it, inputs a light tint of it.";
          "")
  in
  ( {
      name = String.trim doc.title;
      buyer = section "Buyer";
      promise = section "Promise";
      tabs;
      tabs_line;
      accent;
    },
    List.rev !out )

let check_tabs plan keys =
  if plan.tabs = [] then []
  else
    List.filter_map
      (fun k ->
        if List.exists (fun t -> t.key = k) plan.tabs then None
        else
          Some
            ( plan.tabs_line,
              Printf.sprintf "Sheet %s is not in the concept's Tabs." (Text.quote k),
              "Plan every sheet with its job, or remove it." ))
      keys
    @ List.filter_map
        (fun t ->
          if List.mem t.key keys then None
          else
            Some
              ( t.line,
                Printf.sprintf "Tab %s has no sheet in workbook.json." (Text.quote t.key),
                "Build the sheet, or take it out of the plan." ))
        plan.tabs

let%test "the budget's concept reads whole" =
  let p, problems =
    read
      "# Spreadsheet: Paycheck Budget\n\n\
       ## Buyer\n\
       People paid monthly.\n\
       - Not for: businesses.\n\n\
       ## Promise\n\
       See what is left.\n\n\
       ## Tabs\n\
       | Tab | Job |\n\
       | --- | --- |\n\
       | start | explains the three steps |\n\
       | log | holds every payment |\n\n\
       ## Look\n\
       Accent: #2F5D50\n"
  in
  problems = [] && p.name = "Paycheck Budget" && p.accent = "#2F5D50"
  && List.map (fun t -> t.key) p.tabs = [ "start"; "log" ]
  && List.map (fun (_, m, _) -> m) (check_tabs p [ "start"; "year" ])
     = [
         "Sheet \"year\" is not in the concept's Tabs.";
         "Tab \"log\" has no sheet in workbook.json.";
       ]

let%test "a buyer without Not for, a tab without a job, an accent that is no colour" =
  let _, problems =
    read
      "# Spreadsheet: X\n\n\
       ## Buyer\n\
       Anyone.\n\n\
       ## Promise\n\
       P.\n\n\
       ## Tabs\n\
       | Tab | Job |\n\
       | --- | --- |\n\
       | log | x |\n\n\
       ## Look\n\
       Accent: green\n"
  in
  List.map (fun (_, m, _) -> m) problems
  = [
      "Buyer has no \"Not for:\" line.";
      "Tab \"log\" has no job.";
      "Look has no valid \"Accent:\" color (got \"green\").";
    ]
