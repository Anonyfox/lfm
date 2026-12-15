(* A live dev, past startup and its first publish. Sample process CPU on both
   sides of a ten second sleep so startup and shutdown do not count as idle. *)

let read_command command args =
  let ic = Unix.open_process_args_in command (Array.of_list (command :: args)) in
  Fun.protect
    ~finally:(fun () -> ignore (Unix.close_process_in ic))
    (fun () -> String.trim (input_line ic))

let cpu pid =
  let pid = string_of_int pid in
  let stat = "/proc/" ^ pid ^ "/stat" in
  if Sys.file_exists stat then
    let ticks = float_of_string (read_command "getconf" [ "CLK_TCK" ]) in
    let text = In_channel.with_open_bin stat input_line in
    let i = String.rindex text ')' + 2 in
    let fields = String.split_on_char ' ' (String.sub text i (String.length text - i)) in
    (float_of_string (List.nth fields 11) +. float_of_string (List.nth fields 12)) /. ticks
  else
    (* Darwin ps reports hundredths of a second. *)
    String.split_on_char ':' (read_command "ps" [ "-o"; "time="; "-p"; pid ])
    |> List.fold_left (fun seconds field -> (60. *. seconds) +. float_of_string field) 0.

let measure exe dir =
  let rd, wr = Unix.pipe ~cloexec:true () in
  let pid =
    Unix.create_process exe [| exe; "dev"; "--port"; "0"; dir |] Unix.stdin wr Unix.stderr
  in
  Unix.close wr;
  let ic = Unix.in_channel_of_descr rd in
  let rec reap n =
    match Unix.waitpid [ Unix.WNOHANG ] pid with
    | 0, _ when n > 0 ->
        Unix.sleepf 0.02;
        reap (n - 1)
    | 0, _ ->
        Unix.kill pid Sys.sigkill;
        ignore (Unix.waitpid [] pid)
    | _ -> ()
    | exception Unix.Unix_error (EINTR, _, _) -> reap n
  in
  Fun.protect ~finally:(fun () ->
      close_in_noerr ic;
      (try Unix.kill pid Sys.sigterm with Unix.Unix_error (ESRCH, _, _) -> ());
      reap 150)
  @@ fun () ->
  if
    Unix.select [ rd ] [] [] 60. = ([], [], [])
    || not (String.starts_with ~prefix:"lfm dev  " (input_line ic))
  then failwith "lfm dev did not start";
  Unix.sleepf 0.25;
  let before = cpu pid in
  Unix.sleepf 10.;
  let percent = (cpu pid -. before) *. 10. in
  Printf.printf "  lfm dev idle for 10 s: %.2f%% CPU\n%!" percent;
  if percent > 0.25 then failwith "lfm dev is not idle"
