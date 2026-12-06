(* Each budget runs its command many times and compares the median wall time with the limit. Medians,
   because a shared machine adds outliers that say nothing about lfm. *)

let median l =
  let a = Array.of_list l in
  Array.sort compare a;
  a.(Array.length a / 2)

let time_run exe args =
  let devnull = Unix.openfile "/dev/null" [ Unix.O_WRONLY ] 0 in
  let t0 = Unix.gettimeofday () in
  let pid = Unix.create_process exe (Array.of_list (exe :: args)) Unix.stdin devnull devnull in
  ignore (Unix.waitpid [] pid);
  Unix.close devnull;
  (Unix.gettimeofday () -. t0) *. 1000.

let budgets =
  (* name, arguments, limit in ms *)
  [ ("process start (lfm --help)", [ "--help" ], 10.); ("lfm version", [ "version" ], 10.) ]

let () =
  let exe = Sys.argv.(1) in
  let failed = ref 0 in
  List.iter
    (fun (name, args, limit) ->
      for _ = 1 to 10 do
        ignore (time_run exe args)
      done;
      let m = median (List.init 101 (fun _ -> time_run exe args)) in
      let ok = m <= limit in
      if not ok then incr failed;
      Printf.printf "  %s  %-28s median %5.2f ms  budget %4.0f ms\n"
        (if ok then "ok  " else "OVER")
        name m limit)
    budgets;
  exit (if !failed > 0 then 1 else 0)
