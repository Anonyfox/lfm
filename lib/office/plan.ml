open Lfm_base
module C = Lfm_concept.Concept

type kind = {
  files : string;
  file : string;
  example : string;
  translate : string;
  not_for : string;
  job : string;
  unused : (string * string) list;
}

type planned = { key : string; job : string; langs : string list; line : int }

type t = {
  name : string;
  buyer : string;
  promise : string;
  planned : planned list;
  look : Theme.look;
  look_line : int;
}

let file = "concept.md"

(* A file's name: lowercase letters, digits and hyphens, starting with a letter or digit. *)
let key_ok k =
  k <> ""
  && (match k.[0] with 'a' .. 'z' | '0' .. '9' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) k

let read k text =
  let specs =
    [
      { C.name = "Buyer"; optional = false };
      { name = "Promise"; optional = false };
      { name = k.files; optional = false };
      { name = "Look"; optional = false };
      { name = "Changelog"; optional = true };
    ]
  in
  let columns = [ k.file; "Job" ] in
  (* The optional third column: the languages a file is written in, when not all. *)
  let with_langs = columns @ [ "Languages" ] in
  let noun = String.lowercase_ascii k.files in
  let out = ref [] in
  let add line message fix = out := (max 1 line, message, fix) :: !out in
  let doc, problems, last =
    C.parse_format ~heading:("# " ^ k.files ^ ": ") ~what:"<product name>" ~specs ~file text
  in
  List.iter (fun (p : Lfm_research.Md.problem) -> add p.line p.message p.hint) problems;
  List.iter
    (fun (s : C.spec) ->
      if (not s.optional) && C.find doc s.name = None then
        add last
          ("Missing section " ^ s.name ^ ".")
          ("Write every section; the " ^ noun ^ " are written against it."))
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
                let i = ref 0 in
                while !i < String.length t && (t.[!i] = '-' || t.[!i] = '*' || t.[!i] = ' ') do
                  incr i
                done;
                String.starts_with ~prefix:"not for:" (String.sub t !i (String.length t - !i)))
              s.lines) ->
      add s.line "Buyer has no \"Not for:\" line." k.not_for
  | _ -> ());
  let planned =
    match C.find doc k.files with
    | None -> []
    | Some s ->
        let rows, header =
          match C.table s with_langs with rows, true -> (rows, true) | _ -> C.table s columns
        in
        if not header then
          add s.line
            (k.files ^ " needs a table with the columns " ^ String.concat " | " columns ^ ".")
            ("Plan every " ^ String.lowercase_ascii k.file
           ^ " as one row: its file name without .md and what the buyer does with it.");
        let seen = Hashtbl.create 8 in
        List.filter_map
          (fun (row : C.row) ->
            let cells =
              match row.cells with
              | [ d; job ] -> Some (d, job, "")
              | [ d; job; l ] -> Some (d, job, l)
              | _ -> None
            in
            match cells with
            | Some (d, job, langs) ->
                let key =
                  let t = String.trim d in
                  let n = String.length t in
                  if n >= 2 && t.[0] = '`' && t.[n - 1] = '`' then String.sub t 1 (n - 2) else t
                in
                let job = String.trim job in
                if not (key_ok key) then
                  add row.rn
                    (Printf.sprintf
                       "%s %s is not a file name of lowercase letters, digits and hyphens." k.file
                       (Text.quote key))
                    ("Name it as its Markdown file, such as " ^ k.example ^ " for en/" ^ k.example
                   ^ ".md.")
                else if Hashtbl.mem seen key then
                  add row.rn
                    (Printf.sprintf "%s %s is planned twice." k.file (Text.quote key))
                    ("Plan each " ^ String.lowercase_ascii k.file ^ " once.");
                Hashtbl.replace seen key ();
                if List.length (Text.words job) < 3 then
                  add row.rn (Printf.sprintf "%s %s has no job." k.file (Text.quote key)) k.job;
                let langs =
                  String.split_on_char ',' langs
                  |> List.map (fun l -> String.lowercase_ascii (String.trim l))
                  |> List.filter (( <> ) "")
                in
                Some { key; job; langs; line = row.rn }
            | None ->
                add row.rn
                  (Printf.sprintf "%s row has %d cells; the table has 2 or 3 columns." k.files
                     (List.length row.cells))
                  (Printf.sprintf
                     "Fill %s and Job, and Languages when the %s is not in every language." k.file
                     (String.lowercase_ascii k.file));
                None)
          rows
  in
  let look_section = C.find doc "Look" in
  let look, look_problems = Theme.parse_look look_section in
  List.iter (fun (p : Theme.problem) -> add p.line p.message p.hint) look_problems;
  (* Look lines this kind does not set would change nothing. *)
  Option.iter
    (fun s ->
      List.filter_map
        (fun (label, why) ->
          Option.map
            (fun (_, line) ->
              ( line,
                Printf.sprintf "Look's \"%s:\" does nothing on a %s." label
                  (String.lowercase_ascii k.file),
                "Leave it out; " ^ why ))
            (C.field s label))
        k.unused
      |> List.sort compare
      |> List.iter (fun (line, m, fix) -> add line m fix))
    look_section;
  ( {
      name = String.trim doc.title;
      buyer = section "Buyer";
      promise = section "Promise";
      planned;
      look;
      look_line = (match look_section with Some s -> s.line | None -> 1);
    },
    List.rev !out )
