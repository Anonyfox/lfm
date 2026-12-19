open Lfm_base
module T = Lfm_tty.Tty

(* A reader that goes away (lfm compile | head) is not an error: the output it no longer wants is
   dropped. SIGPIPE is ignored, so a write fails with EPIPE instead of killing the process. *)
let broken_pipe = function
  | Sys_error m -> String.ends_with ~suffix:"Broken pipe" m
  | Unix.Unix_error (Unix.EPIPE, _, _) -> true
  | _ -> false

(* Every command answers with one report: JSON on stdout, or text for people on [stream]. *)
let emit ?body ?(stream = `Stdout) ~json (r : Report.t) =
  if json then print_endline (Json.to_string (Report.to_json r))
  else
    match stream with
    | `Stdout -> print_string (Render.report ?body (T.detect Unix.stdout) r)
    | `Stderr -> prerr_string (Render.report ?body (T.detect Unix.stderr) r)

(* Output a reader may have stopped reading (lfm compile | head): the exit code stands. *)
let quietly f = try f () with e when broken_pipe e -> ()

(* A command-line mistake exits 2, whichever command found it; otherwise the report decides. *)
let exit_code ~strict (r : Report.t) =
  if List.exists (fun (d : Diagnostic.t) -> d.rule = Rule.id Cli_rules.usage) r.findings then 2
  else Report.exit_code ~strict_warnings:strict r

let print_report ?body ~json ~strict (r : Report.t) =
  quietly (fun () -> emit ?body ~json r);
  exit_code ~strict r

let failed command findings next = Report.make command ~findings ~next

let profile (p : Args.parsed) =
  match Args.value p Spec.profile with
  | Some name when not (Lfm_site.Discover.profile_name name) ->
      ( None,
        [
          Lfm_base.Rule.report Cli_rules.usage
            (Printf.sprintf "%s is not a profile's name." (Lfm_base.Text.quote name))
            ~fix:"Name it like a slug, as its files are: --profile preview reads lfm.preview.json.";
        ] )
  | v -> (v, [])

let lines ls _ = String.concat "" (List.map (fun l -> "  " ^ l ^ "\n") ls)

let%test "a command-line mistake exits 2, whichever command reports it" =
  let usage = Rule.report Cli_rules.usage "m" ~fix:"f" in
  exit_code ~strict:false (Report.make "config" ~findings:[ usage ] ~next:"n") = 2
  && exit_code ~strict:false (Report.make "config" ~next:"n") = 0
  && match Args.parse [ "bogus" ] with Args.Usage_error _ -> true | _ -> false
