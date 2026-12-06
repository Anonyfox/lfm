let () =
  let dir = Sys.argv.(1) and n = int_of_string Sys.argv.(2) in
  let t = Unix.gettimeofday () in
  for _ = 1 to n do
    match Lfm_site.Discover.discover Lfm_compile.Project.fs dir with
    | Ok p -> ignore (Lfm_compile.Build.compile p)
    | Error _ -> failwith "discover"
  done;
  Printf.printf "compile (in memory, no publish): %.1f ms each\n"
    ((Unix.gettimeofday () -. t) *. 1000. /. float n)
