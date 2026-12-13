open Lfm_base
open Output

(* lfm version: this lfm and the engines linked into it. *)
let run ~json (_ : Args.parsed) =
  let engines = Lfm_native.engines () in
  let data =
    [
      Lfm_lang.Freq.attribution;
      Lfm_lang.Vectors.attribution;
      Lfm_lang.Norms.attribution;
      Lfm_native.Xsd.attribution;
    ]
  in
  let body _ =
    Printf.sprintf "engines  %s\ndata     %s\n"
      (String.concat " · " (List.map (fun (k, v) -> k ^ " " ^ v) engines))
      (String.concat "\n         " data)
  in
  print_report ~body ~json ~strict:false
    (Report.make "version" ~headline:("lfm " ^ Version.current)
       ~data:
         [
           ("version", `String Version.current);
           ("engines", `Assoc (List.map (fun (k, v) -> (k, `String v)) engines));
           ("data", `List (List.map (fun d -> `String d) data));
         ]
       ~next:"run lfm for the guide")
