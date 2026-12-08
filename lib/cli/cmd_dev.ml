open Lfm_base
module T = Lfm_tty.Tty
open Output

(* lfm dev [path]: serve the site, recompiling on every change (section 9). *)
let run ~json (p : Args.parsed) =
  let dir = match p.positionals with d :: _ -> d | [] -> "." in
  let port =
    match Args.value p Spec.port with
    | None -> Ok 8080
    | Some s -> (
        match int_of_string_opt s with Some n when n >= 0 && n < 65536 -> Ok n | _ -> Error s)
  in
  match (port, Lfm_site.Discover.discover Lfm_compile.Project.fs dir) with
  | Error s, _ ->
      print_report ~json ~strict:false
        (Report.make "dev"
           ~findings:
             [
               Rule.report Cli_rules.usage
                 (Printf.sprintf "%s is not a port." (Text.quote s))
                 ~fix:"Give a number from 0 to 65535; 0 picks a free one.";
             ]
           ~next:"run lfm dev with a port number")
  | _, Error ds ->
      print_report ~json ~strict:false
        (failed "dev" ds "fix the folders above, then run lfm dev again")
  | Ok port, Ok project -> (
      let log =
        Lfm_tty.Log.create
          ~width:(fun () -> Lfm_native.Term.width Unix.stdout)
          ~out:(fun s ->
            quietly (fun () ->
                print_string s;
                flush stdout))
          (T.detect Unix.stdout)
      in
      match
        Lfm_par.run (fun par ->
            Lfm_dev.Dev.run ~par ~port ~open_:(Args.has p Spec.open_) ~log project)
      with
      | Lfm_dev.Dev.Already url ->
          print_report ~json ~strict:false
            (Report.make "dev"
               ~headline:("lfm dev is already serving this site at " ^ url)
               ~data:[ ("url", `String url) ]
               ~next:("open " ^ url))
      | Lfm_dev.Dev.Served -> 0
      | Lfm_dev.Dev.Failed why ->
          print_report ~json ~strict:false
            (Report.make "dev"
               ~findings:
                 [
                   Rule.report Lfm_compile.Compile_rules.failed why
                     ~fix:"Free the port, or pass --port 0.";
                 ]
               ~next:"run lfm dev again"))
