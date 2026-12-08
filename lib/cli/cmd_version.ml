open Lfm_base
open Output

(* lfm version: this lfm and the engines linked into it. *)
let run ~json (_ : Args.parsed) =
  let engines = Lfm_native.engines () in
  let body _ =
    Printf.sprintf "engines  %s\n"
      (String.concat " · " (List.map (fun (k, v) -> k ^ " " ^ v) engines))
  in
  print_report ~body ~json ~strict:false
    (Report.make "version" ~headline:("lfm " ^ Version.current)
       ~data:
         [
           ("version", `String Version.current);
           ("engines", `Assoc (List.map (fun (k, v) -> (k, `String v)) engines));
         ]
       ~next:"run lfm for the guide")
