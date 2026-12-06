(* The process: arguments in, exit code out (Lfm_cli.Cli decides it, output flushed). *)
let () =
  Unix._exit (Lfm_cli.Cli.main (match Array.to_list Sys.argv with _ :: args -> args | [] -> []))
