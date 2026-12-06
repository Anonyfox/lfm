(* The process: arguments in, exit code out. Output is flushed before exiting. A reader that went
   away (lfm compile | head) changes nothing; output that could not be written (a full disk) is an
   error even when the command succeeded. *)
let () =
  let code = Lfm_cli.Cli.main (match Array.to_list Sys.argv with _ :: args -> args | [] -> []) in
  let flushed oc =
    match flush oc with
    | () -> true
    | exception Sys_error m when String.ends_with ~suffix:"Broken pipe" m -> true
    | exception Sys_error _ -> false
  in
  let out_ok = flushed stdout in
  let err_ok = flushed stderr in
  let code = if (out_ok && err_ok) || code <> 0 then code else 1 in
  (if not out_ok then try prerr_endline "lfm: the output could not be written." with _ -> ());
  Unix._exit code
