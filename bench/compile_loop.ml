(* The pipeline as lfm compile runs it (on every core, in memory, no publish), repeated in one process
   as lfm dev and the agent service repeat it, for profiling without process start-up:

     compile_loop <site folder> <runs> [<file to touch>]

   With a file, a byte is appended to it before every run after the first and removed at the end: a
   save, as the dev server sees one. *)
let () =
  match Array.to_list Sys.argv with
  | _ :: dir :: runs :: touch
    when Option.fold ~none:false ~some:(fun n -> n > 0) (int_of_string_opt runs) ->
      let n = int_of_string runs in
      let touch = match touch with [ f ] -> Some f | _ -> None in
      let original = Option.map (fun f -> In_channel.with_open_bin f In_channel.input_all) touch in
      let save i =
        Option.iter
          (fun f ->
            Out_channel.with_open_bin f (fun oc ->
                output_string oc (Option.get original);
                output_string oc (if i mod 2 = 0 then "\n" else " \n")))
          touch
      in
      let discover () =
        match Lfm_site.Discover.discover Lfm_compile.Project.fs dir with
        | Error _ ->
            prerr_endline ("compile_loop: no lfm page or site at " ^ dir);
            exit 2
        | Ok p -> p
      in
      Fun.protect ~finally:(fun () ->
          Option.iter
            (fun f ->
              Out_channel.with_open_bin f (fun oc -> output_string oc (Option.get original)))
            touch)
      @@ fun () ->
      Lfm_par.run @@ fun par ->
      ignore (Lfm_compile.Build.compile ~par (discover ()));
      let t = Unix.gettimeofday () in
      for i = 1 to n do
        save i;
        ignore (Lfm_compile.Build.compile ~par (discover ()))
      done;
      Printf.printf "compile again (in memory, no publish%s): %.1f ms each\n"
        (if touch = None then "" else ", one file saved")
        ((Unix.gettimeofday () -. t) *. 1000. /. float n)
  | _ ->
      prerr_endline "usage: compile_loop <site folder> <runs> [<file to touch>]";
      exit 2
