open Lfm_base
module C = Lfm_concept.Concept

type row = {
  n : int;
  summary : string;
  changed : string;
  opened : string list;
  closed : string list;
  time : string;
  line : int;
}

type t = { rows : row list; left_open : string list }

let file = "ledger.md"
let empty = { rows = []; left_open = [] }
let cols = [ "#"; "Summary"; "Changed"; "Opened"; "Closed"; "Time" ]
let threads s = List.filter (( <> ) "") (List.map String.trim (String.split_on_char ';' s))
let key s = Utf8.lowercase (String.trim s)

let parse ~file:path text =
  let found = ref [] in
  let add line msg fix = found := Rule.at Book_rules.ledger path ~line msg ~fix :: !found in
  let doc, problems, last =
    C.parse_format ~heading:"# Ledger: " ~what:"<working name>"
      ~specs:[ { C.name = "Chapters"; optional = false } ]
      ~file:path text
  in
  List.iter (fun (p : Lfm_research.Md.problem) -> add p.line p.message p.hint) problems;
  match C.find doc "Chapters" with
  | None ->
      add last "The ledger has no Chapters section." "Write ## Chapters with its table.";
      (empty, List.rev !found)
  | Some s ->
      let rows, ok = C.table s cols in
      if not ok then
        add s.line "The ledger's table is not | # | Summary | Changed | Opened | Closed | Time |."
          "Write the table with exactly these columns.";
      let rows =
        List.filter_map
          (fun (r : C.row) ->
            match r.cells with
            | [ n; summary; changed; opened; closed; time ] -> (
                match int_of_string_opt (String.trim n) with
                | Some n ->
                    Some
                      {
                        n;
                        summary = String.trim summary;
                        changed = String.trim changed;
                        opened = threads opened;
                        closed = threads closed;
                        time = String.trim time;
                        line = r.rn;
                      }
                | None ->
                    add r.rn "A ledger row has no chapter number."
                      "Write the chapter's number in #.";
                    None)
            | _ -> None)
          rows
      in
      let left_open = match C.field s "Left open" with Some (v, _) -> threads v | None -> [] in
      ({ rows; left_open }, List.rev !found)

let check ~file:path ~(plan : Plan.t) ~written ~complete t =
  let found = ref [] in
  let add line msg fix = found := Rule.at Book_rules.ledger path ~line msg ~fix :: !found in
  List.iter
    (fun ((r : Plan.row), text) ->
      match List.find_opt (fun (l : row) -> l.n = r.n) t.rows with
      | None ->
          add 1
            (Printf.sprintf "Chapter %d is written but has no ledger row." r.n)
            "Add its row: a summary of 50 words or fewer, what changed, threads opened and closed, \
             the time."
      | Some l ->
          let low = Utf8.lowercase text in
          List.iter
            (fun name ->
              (* A first-person narrator is "I" on the page, named only in the ledger. *)
              if
                Some name <> plan.narrator && Text.contains l.summary name
                && not (Text.contains low (Utf8.lowercase name))
              then
                add l.line
                  (Printf.sprintf "Chapter %d's summary names %s, whom the chapter never mentions."
                     r.n name)
                  "Write the summary from the chapter as it stands.")
            (List.map fst plan.cast);
          if Lfm_lang.Split.word_count l.summary > 50 then
            add l.line
              (Printf.sprintf "Chapter %d's summary has more than 50 words." r.n)
              "Say what happened and what changed; the chapter holds the rest.")
    written;
  let opened = Hashtbl.create 16 in
  List.iter
    (fun (l : row) ->
      List.iter
        (fun c ->
          if not (Hashtbl.mem opened (key c)) then
            add l.line
              (Printf.sprintf "Chapter %d closes %s, which no earlier chapter opened." l.n
                 (Text.quote c))
              "Close the thread by the name it was opened with, or open it first."
          else Hashtbl.remove opened (key c))
        l.closed;
      List.iter (fun o -> Hashtbl.replace opened (key o) (o, l.n)) l.opened)
    (List.sort (fun (a : row) b -> compare a.n b.n) t.rows);
  if complete then
    Hashtbl.iter
      (fun k (o, n) ->
        if not (List.exists (fun x -> key x = k) t.left_open) then
          add 1
            (Printf.sprintf "Thread %s, opened in chapter %d, is never closed." (Text.quote o) n)
            "Close it in the chapter that answers it, or add it to Left open: below the table when \
             the book leaves it open on purpose.")
      opened;
  List.rev !found

let open_threads t =
  let opened = Hashtbl.create 16 in
  List.iter
    (fun (l : row) ->
      List.iter (fun c -> Hashtbl.remove opened (key c)) l.closed;
      List.iter (fun o -> Hashtbl.replace opened (key o) (o, l.n)) l.opened)
    (List.sort (fun (a : row) b -> compare a.n b.n) t.rows);
  List.sort (fun (_, a) (_, b) -> compare a b) (Hashtbl.fold (fun _ v acc -> v :: acc) opened [])

let names t =
  List.concat_map
    (fun (l : row) ->
      List.filter
        (fun w ->
          let c, _ = Utf8.decode w 0 in
          Utf8.lower_cp c <> c)
        (Lfm_lang.Split.words l.changed))
    t.rows

let%prop
    "never raises on ledger-like input; rows sit at lines and open threads were opened [budget \
     300ms: 500 generated ledgers]" =
  let pieces =
    [
      "# Ledger: Test";
      "## Chapters";
      "| # | Summary | Changed | Opened | Closed | Time |";
      "| --- | --- | --- | --- | --- | --- |";
      "| 1 | Marie zieht ein. | Marie wohnt oben | Der Schlüssel; Der Brief | | Montag |";
      "| 2 | x | y | | der schlüssel | Dienstag |";
      "| 2 | x | y | A;;B | A | |";
      "| x | a | b | c | d | e |";
      "| 1 | a |";
      "Left open: Der Brief; Die Tür";
      "Left open:";
      "|";
      "\xe2\x80";
      "";
    ]
  in
  let gen =
    QCheck2.Gen.(
      map (String.concat "\n")
        (list_size (int_range 0 30) (oneof [ oneof_list pieces; string_small ])))
  in
  Fennec_hunt_prop.forall ~count:500 gen (fun text ->
      let n = List.length (String.split_on_char '\n' text) in
      let t, ds = parse ~file:"ledger.md" text in
      let opened = List.concat_map (fun r -> List.map key r.opened) t.rows in
      List.for_all (fun r -> r.line >= 1 && r.line <= n) t.rows
      && List.for_all
           (fun (d : Diagnostic.t) ->
             match d.location with
             | Some { at = Some p; _ } -> p.line >= 1 && p.line <= n + 1
             | _ -> true)
           ds
      && List.for_all (fun (th, _) -> List.mem (key th) opened) (open_threads t))
