(* The process: arguments in, exit code out. Output is flushed before exiting; a reader that went
   away by then (lfm compile | head) changes nothing. *)
let () =
  let code = Lfm_cli.Cli.main (match Array.to_list Sys.argv with _ :: args -> args | [] -> []) in
  match
    flush stdout;
    flush stderr
  with
  | () -> exit code
  | exception Sys_error _ -> Unix._exit code
