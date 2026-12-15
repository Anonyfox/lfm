type planned = Lfm_office.Plan.planned = {
  key : string;
  job : string;
  langs : string list;
  line : int;
}

type t = Lfm_office.Plan.t = {
  name : string;
  buyer : string;
  promise : string;
  planned : planned list;
  look : Lfm_office.Theme.look;
  look_line : int;
}

let file = Lfm_office.Plan.file

let kind =
  {
    Lfm_office.Plan.files = "Documents";
    file = "Document";
    example = "invoice";
    translate = "translate it";
    not_for = "Say who this set is not for; it keeps the documents few and the listing honest.";
    job = "Say what the buyer does with this document.";
    unused = [];
  }

let read = Lfm_office.Plan.read kind

(* ── Tests ── *)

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
  && List.map (fun d -> d.key) p.planned = [ "invoice" ]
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
      |> Lfm_base.Text.replace_all ~sub:"| Document | Job |\n| --- | --- |"
           ~by:"| Document | Job | Languages |\n| --- | --- | --- |")
  in
  problems = []
  && List.map (fun d -> (d.key, d.langs)) p.planned = [ ("vat-invoice", [ "de" ]); ("reply", []) ]
