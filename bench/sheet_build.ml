(* A spreadsheet deliverable checked and built in process, repeated: workbook.json read, every
   edition laid out and computed with every dataset, the .xlsx files written and re-read by the
   package and use checks; then once more with the native second opinion and schema validation.
   Prints each run's findings once and the median times. The spec's budget: 3,000 formulas
   evaluated, written and checked under 30 ms; with the second opinion under 60 ms (spreadsheet.md 9).

     sheet_build <deliverables/spreadsheet folder>... [runs] *)
open Lfm_spreadsheet

let median l =
  let a = Array.of_list l in
  Array.sort compare a;
  a.(Array.length a / 2)

let () =
  Lfm_par.run @@ fun par ->
  let args = List.tl (Array.to_list Sys.argv) in
  let runs, dirs =
    match List.rev args with
    | n :: rest when int_of_string_opt n <> None -> (int_of_string n, List.rev rest)
    | _ -> (15, args)
  in
  List.iter
    (fun dir ->
      let input =
        {
          Deliverable.dir;
          config = None;
          config_file = "lfm.json";
          offers = [];
          offer = None;
          taken = (fun _ -> false);
          today = 46314;
          lang = "en";
          seller = None;
          copy = None;
        }
      in
      let time verify =
        let t0 = Unix.gettimeofday () in
        let t = Deliverable.make ~par ~verify input in
        (t, (Unix.gettimeofday () -. t0) *. 1000.)
      in
      let quiet ~today:_ _ = [] in
      let t, _ = time quiet in
      let own = median (List.init runs (fun _ -> snd (time quiet))) in
      let t2, _ = time (Deliverable.native ~par ~file:"workbook.json") in
      let vf =
        List.map
          (fun (f : Deliverable.file) ->
            { Verify.name = f.name; bytes = f.bytes; written = f.written })
          t.files
      in
      let ms f =
        let t0 = Unix.gettimeofday () in
        ignore (f ());
        (Unix.gettimeofday () -. t0) *. 1000.
      in
      let recalc =
        median (List.init 5 (fun _ -> ms (fun () -> Verify.second_opinion ~today:46314 vf)))
      in
      let schema = median (List.init 5 (fun _ -> ms (fun () -> Verify.schema vf))) in
      Printf.printf "  second opinion %.1f ms, schemas %.1f ms\n" recalc schema;
      let all =
        median
          (List.init
             (max 3 (runs / 3))
             (fun _ -> snd (time (Deliverable.native ~par ~file:"workbook.json"))))
      in
      Printf.printf "%s: %d formulas, %d files, %d KB; %.1f ms, with the native engines %.1f ms\n"
        dir t.formulas (List.length t.files)
        (List.fold_left (fun a (f : Deliverable.file) -> a + String.length f.bytes) 0 t.files / 1024)
        own all;
      List.iter
        (fun (d : Lfm_base.Diagnostic.t) ->
          if Lfm_base.Rule_id.to_string d.rule <> "spreadsheet.config" then
            Printf.printf "  %s %s %s\n"
              (Lfm_base.Rule_id.to_string d.rule)
              (Lfm_base.Severity.to_string d.severity)
              d.message)
        t2.findings)
    dirs
