(* dune exec bench/agent_state.exe -- /scratch/copy-of-the-135-page-site
   This fixture does not publish. Exercise the disk fallback and one real
   cursor, including the Stop gate, on top of the stamps and verdict. *)
open Lfm_base
open Lfm_agent

let check condition why = if not condition then failwith why

let () =
  let root = Unix.realpath Sys.argv.(1) in
  Unix.chdir root;
  Lfm_par.run @@ fun par ->
  let run stop =
    Fallback.check ~par ~wait:60. ~borrowed:false ~printed:false ~stop ~root ~file:None
      ~harness:"bench" ~session:"size"
  in
  State.remove (Fallback.cursor_file root "bench" "size");
  let first = run false in
  check (first <> "" && run false = "") "expected findings once";
  check (run true <> "" && run true = "") "expected Stop to block once";
  let v = Option.get (Verdict.latest root) in
  check (v.pages = 135 && List.length v.findings = 5840) "expected the 135-page fixture";
  (match Service.judge ~par root with
  | Ok (_, stored, `Stored) when stored = v -> ()
  | _ -> failwith "verdict was not reusable");
  State.record root
    { time = Unix.gettimeofday (); path = "index/page.html"; sessions = [ "bench" ] };
  State.append root "answers.jsonl" (Json.to_string (`Assoc [ ("answer", `String first) ]));
  let dir = State.dir root in
  let size rel = (Unix.stat (Filename.concat dir rel)).st_size in
  let bytes =
    List.fold_left
      (fun sum name ->
        let n = size name in
        Printf.printf "%s %d\n" name n;
        sum + n)
      0 (Fs.files_under dir)
  in
  Printf.printf "total %d bytes\n%!" bytes;
  check (size "sources" > 0 && bytes < 400_000) "agent state must stay below 400 KB"
