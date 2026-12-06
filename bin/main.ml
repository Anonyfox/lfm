(* A reader that goes away (lfm compile | head) ends lfm quietly, as with any Unix tool: the output it
   no longer wants is dropped, and the exit code stands. *)
let () =
  let code =
    try Lfm_cli.Cli.main (List.tl (Array.to_list Sys.argv))
    with Sys_error m when String.ends_with ~suffix:"Broken pipe" m -> 0
  in
  match
    flush stdout;
    flush stderr
  with
  | () -> exit code
  | exception Sys_error _ -> Unix._exit code
