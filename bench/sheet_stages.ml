(* Where a spreadsheet's compile time goes, stage by stage, per run of every edition and dataset:

     sheet_stages <deliverables/spreadsheet folder> [runs] *)
open Lfm_spreadsheet

let () =
  let dir = Sys.argv.(1) in
  let runs = if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else 10 in
  let src = Option.get (Lfm_base.Fs.read (Filename.concat dir "workbook.json")) in
  let times = Hashtbl.create 8 in
  let only = Sys.getenv_opt "ONLY" in
  let stage name f =
    (match only with
    | Some o when o = name ->
        for _ = 1 to 20 do
          ignore (f ())
        done
    | _ -> ());
    let t0 = Unix.gettimeofday () in
    let x = f () in
    let dt = (Unix.gettimeofday () -. t0) *. 1000. in
    Hashtbl.replace times name (dt +. Option.value ~default:0. (Hashtbl.find_opt times name));
    x
  in
  for _ = 1 to runs do
    let w = stage "read" (fun () -> fst (Result.get_ok (Workbook.read src))) in
    ignore (stage "validate" (fun () -> Workbook.validate w));
    List.iter
      (fun e ->
        let ed = stage "layout" (fun () -> fst (Layout.make ~now:46314 w e)) in
        let ds = "empty" :: List.filter (( <> ) "empty") (List.map fst w.datasets) in
        let fills =
          List.map
            (fun d ->
              let f = stage "fill" (fun () -> fst (Fill.fill ed w d)) in
              ignore
                (stage "compute" (fun () ->
                     Fill.compute f (Option.value ~default:[] (List.assoc_opt d w.expect))));
              f)
            ds
        in
        List.iter
          (fun f ->
            let x =
              stage "write" (fun () ->
                  Xlsx.write ~created:"2026-01-01T00:00:00Z" (Xlsx.palette "") f)
            in
            ignore (stage "zip" (fun () -> Xlsx.zip x));
            ignore (stage "package" (fun () -> Package.check x.parts));
            (* What of the package check is reading the parts back. *)
            ignore (stage "reread" (fun () -> List.map (fun (_, b) -> Xml.read b) x.parts)))
          (List.filteri (fun i _ -> i < 2) fills);
        ignore (stage "use" (fun () -> Use.check (List.nth fills (List.length fills - 1)))))
      w.editions
  done;
  List.iter
    (fun (k, v) -> Printf.printf "%-10s %6.2f ms\n" k (v /. float runs))
    (List.sort compare (Hashtbl.fold (fun k v acc -> (k, v) :: acc) times []))
