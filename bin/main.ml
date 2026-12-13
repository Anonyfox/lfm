(* The process: arguments in, exit code out (Lfm_cli.Cli decides it, output flushed). *)
let () =
  let code = Lfm_cli.Cli.main (match Array.to_list Sys.argv with _ :: args -> args | [] -> []) in
  Lfm_base.Prof.report ();
  Unix._exit code
