open Lfm_base
open Output
module Cite = Lfm_paper.Cite

let http : Cite.fetch =
 fun url ->
  match
    Eio_main.run @@ fun env ->
    Lfm_net.Http.get
      {
        Lfm_net.Http.net = (Eio.Stdenv.net env :> [ `Generic ] Eio.Net.ty Eio.Resource.t);
        clock = Eio.Stdenv.clock env;
      }
      [ url ]
  with
  | [ { body = Ok b; status; _ } ] when status >= 200 && status < 300 -> Ok b
  | [ { status; body = Ok _; _ } ] -> Error (`Status status)
  | [ { body = Error e; status; _ } ] ->
      if status >= 400 then Error (`Status status) else Error (`Failed e)
  | _ -> Error (`Failed "no answer")
  | exception e -> Error (`Failed (Printexc.to_string e))

let folder = Filename.concat "deliverables" "paper"

let today () =
  let t = Unix.gmtime (Unix.time ()) in
  Printf.sprintf "%04d-%02d-%02d" (t.tm_year + 1900) (t.tm_mon + 1) t.tm_mday

let report ?supply ~fetch ~today ~page id =
  let dir = Filename.concat page folder in
  let fail message fix next =
    Report.make "paper"
      ~findings:[ Rule.report Lfm_paper.Paper_rules.references message ~fix ]
      ~next
  in
  (* One cite at a time per page: each reads, merges and writes references.bib and the lock. *)
  let locked f =
    match
      Lfm_compile.Lock.with_file
        ~file:(Filename.concat (Filename.concat page ".lfm") "paper-cite.lock")
        ~what:"lfm paper cite" f
    with
    | Ok r -> r
    | Error (Lfm_compile.Lock.Busy m | Lfm_compile.Lock.Cannot_open m) -> Error (Cite.Broken m)
  in
  let cite merge =
    locked @@ fun () ->
    Result.bind (merge ()) @@ fun (change : Cite.outcome) ->
    try
      Option.iter (Fs.write_atomic change.bib) change.bibliography;
      Fs.write_atomic change.lock change.lock_text;
      Ok change
    with
    | Sys_error e -> Error (Cite.Broken e)
    | Unix.Unix_error (e, _, p) -> Error (Cite.Broken (p ^ ": " ^ Unix.error_message e))
  in
  match Result.bind (Cite.prepare ?supply ~fetch ~today ~dir id) cite with
  | Ok o ->
      let w = o.work in
      let who = match w.authors with a :: _ -> a.family | [] -> "anonymous" in
      Report.make "paper"
        ~headline:
          (Printf.sprintf "%s [@%s]: %s (%s %s)%s"
             (if o.added then "cite it as" else "already in references.bib as")
             o.cite_key w.title who
             (if w.year > 0 then string_of_int w.year else "n.d.")
             (if w.supplied = [] then ""
              else " \xc2\xb7 supplied, not in the document: " ^ String.concat ", " w.supplied))
        ~data:
          [
            ("key", `String o.cite_key);
            ("added", `Bool o.added);
            ("bib", `String o.bib);
            ("lock", `String o.lock);
            ("source", `String w.source);
            ("doi", `String w.doi);
            ("url", `String w.url);
            ("isbn", `String w.isbn);
            ("supplied", `List (List.map (fun f -> `String f) w.supplied));
            ("arxiv", `String w.arxiv);
            ("title", `String w.title);
            ("year", `Int w.year);
          ]
        ~next:
          (Printf.sprintf
             "cite it as [@%s] where the paper relies on it (entry in %s, record in %s), then lfm \
              compile"
             o.cite_key o.bib o.lock)
  | Error (Cite.Unknown e) ->
      fail e "Give the work's DOI or arXiv id, as its landing page or reference list shows it."
        "find the work's DOI and run lfm paper cite again"
  | Error (Cite.Not_found url) ->
      fail
        (Printf.sprintf "No registry knows %s (asked %s)." (Text.quote id) url)
        "Check the identifier against the work's own page. A work lfm cannot fetch cannot be \
         cited: cite another source for the claim."
        "correct the identifier, or cite another source"
  | Error (Cite.Offline why) ->
      fail
        (Printf.sprintf "The registry could not be reached: %s." why)
        "Run it again where the network reaches api.crossref.org, export.arxiv.org and \
         api.openalex.org; nothing was written."
        "run lfm paper cite again once online"
  | Error (Cite.Broken why) ->
      fail why "Fix or remove the file named; nothing was written."
        "fix the file and run lfm paper cite again"
  | Error (Cite.Incomplete (url, missing)) ->
      let flag = function
        | "title" -> "--title \"<the title>\""
        | "year" -> "--year <YYYY>"
        | f -> "--" ^ f
      in
      fail
        (Printf.sprintf "%s states no %s." url (Text.list_and missing))
        (Printf.sprintf
           "Read the document and pass %s as it gives them (its cover, imprint or footer); a value \
            the document does not state is recorded as supplied, not verified. Nothing was \
            written."
           (Text.list_and (List.map flag missing)))
        "read the document, then run lfm paper cite again with what it lacks"
  | Error (Cite.Retracted w) ->
      fail
        (Printf.sprintf "%s was retracted; it was not written." (Text.quote w.title))
        "Do not rest the paper on a retracted work: cite another source for the claim."
        "cite another source for the claim"

let run ~json (p : Args.parsed) =
  let id = match p.positionals with i :: _ -> i | [] -> "" in
  let page = Option.value ~default:"." (Args.value p Spec.dir) in
  let supply =
    {
      Cite.as_title = Args.value p Spec.cite_title;
      as_year = Option.bind (Args.value p Spec.cite_year) int_of_string_opt;
      as_authors = Args.values p Spec.cite_author;
      as_publisher = Args.value p Spec.cite_publisher;
    }
  in
  print_report ~json ~strict:false (report ~supply ~fetch:http ~today:(today ()) ~page id)

let%test "a failed cite is a paper.references error saying what to do; nothing is written" =
  let page = Filename.concat (Filename.get_temp_dir_name ()) "lfm-cmd-paper-none" in
  let offline _ = Error (`Failed "network unreachable") in
  let r = report ~fetch:offline ~today:"2026-12-13" ~page "10.1038/nature14539" in
  let u = report ~fetch:offline ~today:"2026-12-13" ~page "Smith 2020" in
  Report.errors r = 1
  && Report.errors u = 1
  && (match r.findings with
    | [ d ] ->
        Rule_id.to_string d.rule = "paper.references"
        && Text.contains d.message "could not be reached"
    | _ -> false)
  && not (Sys.file_exists (Filename.concat page "deliverables/paper/references.bib"))

let%test
    "citing two works at once from two domains keeps both: the folder's lock serialises the read, \
     merge and write [budget 500ms: two domains, temporary files]" =
  let page =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "lfm-cmd-paper-race-%d" (Unix.getpid ()))
  in
  Fs.rm_rf page;
  let read name = Option.get (Fs.read (Filename.concat "../paper/testdata" name)) in
  let fetch url =
    (* Slow answers, so both runs reach the files together without the lock. *)
    Unix.sleepf 0.02;
    if url = Cite.crossref_url "10.1038/nature14539" then Ok (read "crossref_lecun.json")
    else if String.starts_with ~prefix:"https://export.arxiv.org/" url then
      Ok (read "arxiv_attention.xml")
    else Error (`Status 404)
  in
  let cite id = Domain.spawn (fun () -> report ~fetch ~today:"2026-12-13" ~page id) in
  let rounds =
    List.init 3 (fun _ ->
        Fs.rm_rf page;
        let a = cite "10.1038/nature14539" and b = cite "1706.03762" in
        let ra = Domain.join a and rb = Domain.join b in
        let bib =
          Option.value ~default:""
            (Fs.read (Filename.concat page (Filename.concat folder "references.bib")))
        in
        let lock =
          Lfm_paper.Lock.parse
            (Option.value ~default:""
               (Fs.read (Filename.concat page (Filename.concat folder "references.lock"))))
        in
        Report.errors ra = 0
        && Report.errors rb = 0
        && List.map (fun (e : Lfm_paper.Refs.entry) -> e.key) (fst (Lfm_paper.Refs.parse bib))
           |> List.sort compare
           = [ "lecun2015deep"; "vaswani2017attention" ]
        && match lock with Ok rs -> List.length rs = 2 | Error _ -> false)
  in
  Fs.rm_rf page;
  List.for_all Fun.id rounds
