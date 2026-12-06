(* The pipeline as lfm compile runs it (on every core, in memory, no publish), repeated, for profiling
   without process start-up: compile_loop <site folder> <runs>. *)
let () =
  match Array.to_list Sys.argv with
  | [ _; dir; runs ] when Option.fold ~none:false ~some:(fun n -> n > 0) (int_of_string_opt runs)
    -> (
      let n = int_of_string runs in
      match Lfm_site.Discover.discover Lfm_compile.Project.fs dir with
      | Error _ ->
          prerr_endline ("compile_loop: no lfm page or site at " ^ dir);
          exit 2
      | Ok p ->
          Lfm_par.run @@ fun par ->
          let t = Unix.gettimeofday () in
          for _ = 1 to n do
            ignore (Lfm_compile.Build.compile ~par p)
          done;
          Printf.printf "compile (in memory, no publish): %.1f ms each\n"
            ((Unix.gettimeofday () -. t) *. 1000. /. float n))
  | _ ->
      prerr_endline "usage: compile_loop <site folder> <runs>";
      exit 2
