open Lfm_base
module C = Lfm_concept.Concept

type planned = { key : string; job : string; langs : string list; line : int }

type t = {
  name : string;
  buyer : string;
  promise : string;
  documents : planned list;
  look : Lfm_office.Theme.look;
  look_line : int;
}

let file = "concept.md"

let specs =
  [
    { C.name = "Buyer"; optional = false };
    { name = "Promise"; optional = false };
    { name = "Documents"; optional = false };
    { name = "Look"; optional = false };
    { name = "Changelog"; optional = true };
  ]

let columns = [ "Document"; "Job" ]

(* The optional third column: the languages a document is written in, when not all. *)
let with_langs = columns @ [ "Languages" ]

(* A document's file name: lowercase letters, digits and hyphens, starting with a letter or digit. *)
let key_ok k =
  k <> ""
  && (match k.[0] with 'a' .. 'z' | '0' .. '9' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) k

let read text =
  let out = ref [] in
  let add line message fix = out := (max 1 line, message, fix) :: !out in
  let doc, problems, last =
    C.parse_format ~heading:"# Documents: " ~what:"<product name>" ~specs ~file text
  in
  List.iter (fun (p : Lfm_research.Md.problem) -> add p.line p.message p.hint) problems;
  List.iter
    (fun (s : C.spec) ->
      if (not s.optional) && C.find doc s.name = None then
        add last
          ("Missing section " ^ s.name ^ ".")
          "Write every section; the documents are written against it.")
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
      add s.line "Buyer has no \"Not for:\" line."
        "Say who this set is not for; it keeps the documents few and the listing honest."
  | _ -> ());
  let documents =
    match C.find doc "Documents" with
    | None -> []
    | Some s ->
        let rows, header =
          match C.table s with_langs with rows, true -> (rows, true) | _ -> C.table s columns
        in
        if not header then
          add s.line
            ("Documents needs a table with the columns " ^ String.concat " | " columns ^ ".")
            "Plan every document as one row: its file name without .md and what the buyer does \
             with it.";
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
                       "Document %s is not a file name of lowercase letters, digits and hyphens."
                       (Text.quote key))
                    "Name it as its Markdown file, such as invoice for en/invoice.md."
                else if Hashtbl.mem seen key then
                  add row.rn
                    (Printf.sprintf "Document %s is planned twice." (Text.quote key))
                    "Plan each document once.";
                Hashtbl.replace seen key ();
                if List.length (Text.words job) < 3 then
                  add row.rn
                    (Printf.sprintf "Document %s has no job." (Text.quote key))
                    "Say what the buyer does with this document.";
                let langs =
                  String.split_on_char ',' langs
                  |> List.map (fun l -> String.lowercase_ascii (String.trim l))
                  |> List.filter (( <> ) "")
                in
                Some { key; job; langs; line = row.rn }
            | None ->
                add row.rn
                  (Printf.sprintf "Documents row has %d cells; the table has 2 or 3 columns."
                     (List.length row.cells))
                  "Fill Document and Job, and Languages when the document is not in every language.";
                None)
          rows
  in
  let look_section = C.find doc "Look" in
  let look, look_problems = Lfm_office.Theme.parse_look look_section in
  List.iter (fun (p : Lfm_office.Theme.problem) -> add p.line p.message p.hint) look_problems;
  ( {
      name = String.trim doc.title;
      buyer = section "Buyer";
      promise = section "Promise";
      documents;
      look;
      look_line = (match look_section with Some s -> s.line | None -> 1);
    },
    List.rev !out )

let%fixture concept ?(documents = "| invoice | Bill a plot holder for the season |") () =
  String.concat "\n"
    [
      "# Documents: Allotment Society Kit";
      "## Buyer";
      "Treasurers of small allotment societies who keep their papers in Word.";
      "- Not for: large clubs with membership software.";
      "## Promise";
      "Every paper of the season, ready to fill.";
      "## Documents";
      "| Document | Job |";
      "| --- | --- |";
      documents;
      "## Look";
      "Text font: Lora";
      "Accent: #8A4B2D";
      "";
    ]

let%test "a plain concept reads with no problems, its documents and look in order" =
  let p, problems = read (concept ()) in
  problems = [] && p.name = "Allotment Society Kit"
  && List.map (fun d -> d.key) p.documents = [ "invoice" ]
  && p.look.text_font = "Lora" && p.look_line = 11

let%test "bad keys, doubles and jobs without words are found at their rows" =
  let _, problems =
    read
      (concept
         ~documents:
           "| Invoice | Bill them |\n| minutes | Record the meeting |\n| minutes | Again the same |"
         ())
  in
  List.map (fun (l, m, _) -> (l, m)) problems
  = [
      (10, "Document \"Invoice\" is not a file name of lowercase letters, digits and hyphens.");
      (10, "Document \"Invoice\" has no job.");
      (12, "Document \"minutes\" is planned twice.");
    ]

let%test "a Languages column limits a document to some languages; empty means all" =
  let p, problems =
    read
      (concept
         ~documents:
           "| vat-invoice | Bill a client with German VAT shown | de |\n\
            | reply | Answer the first enquiry | |"
         ()
      |> Text.replace_all ~sub:"| Document | Job |\n| --- | --- |"
           ~by:"| Document | Job | Languages |\n| --- | --- | --- |")
  in
  problems = []
  && List.map (fun d -> (d.key, d.langs)) p.documents = [ ("vat-invoice", [ "de" ]); ("reply", []) ]
