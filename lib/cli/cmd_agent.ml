open Lfm_base
module T = Lfm_tty.Tty
open Output

let plural = Lfm_base.Human.plural

(* lfm agent attach|detach|status|hook|wait (section 8). *)
let run ~json (action : Spec.agent) (p : Args.parsed) =
  let module A = Lfm_agent in
  let results rs =
    `List
      (List.map
         (fun ((h : A.Harness.t), (r : A.Harness.result)) ->
           `Assoc
             [
               ("harness", `String h.id);
               ("path", `String r.path);
               ("changed", `Bool r.changed);
               ("message", `String r.message);
             ])
         rs)
  in
  let body rs caps =
    String.concat ""
      (List.map
         (fun ((h : A.Harness.t), (r : A.Harness.result)) ->
           Printf.sprintf "  %-13s %s  %s\n" h.name
             (T.styled caps T.Dim (Render.printable r.path))
             r.message)
         rs)
  in
  match action with
  | Hook -> (
      (* Called by a harness: its payload on stdin, its answer on stdout, never a failure. *)
      match Option.bind (Args.value p Spec.harness) A.Registry.find with
      | None -> 0
      | Some harness ->
          let input = A.Tool.input () in
          let out =
            A.Hook.run ~pre:(Args.has p Spec.pre) ~harness ~stop:(Args.has p Spec.stop) ~input ()
          in
          if out <> "" then quietly (fun () -> print_string out);
          0)
  | Attach ->
      let rs = A.Agent.attach () in
      print_report ~json ~strict:false ~body:(body rs)
        (Report.make "agent"
           ~headline:
             (if rs = [] then "no harness found on this machine"
              else Printf.sprintf "attached to %s" (plural (List.length rs) "harness"))
           ~data:[ ("attached", results rs) ]
           ~next:
             (if rs = [] then
                "run lfm compile after each edit; lfm agent attach hooks an agent installed later"
              else "edit pages as usual: each edit answers with what changed"))
  | Detach ->
      let rs = A.Agent.detach () in
      print_report ~json ~strict:false ~body:(body rs)
        (Report.make "agent" ~headline:"lfm's hooks removed"
           ~data:[ ("detached", results rs) ]
           ~next:"run lfm agent attach to install them again")
  | Status ->
      let all = A.Agent.status () in
      let devs = A.Agent.running () in
      let total = List.fold_left (fun sum (s : A.Rpc.status) -> sum + s.resident) 0 devs in
      let date seconds =
        let tm = Unix.localtime seconds in
        Printf.sprintf "%04d-%02d-%02d %02d:%02d:%02d" (tm.tm_year + 1900) (tm.tm_mon + 1)
          tm.tm_mday tm.tm_hour tm.tm_min tm.tm_sec
      in
      let broken = List.filter (fun (s : A.Agent.status) -> not s.works) all in
      let body caps =
        String.concat ""
          (List.map
             (fun (s : A.Agent.status) ->
               Printf.sprintf "  %-13s %s · %s · %s\n" s.harness.name
                 (if s.on_machine then "on this machine" else T.styled caps T.Dim "not installed")
                 (if s.hooked then T.styled caps T.Green "hooked" else "not hooked")
                 (if s.works then "self-test passed" else T.styled caps T.Red "self-test FAILED"))
             all)
        ^ String.concat ""
            (List.map
               (fun (s : A.Rpc.status) ->
                 Printf.sprintf
                   "  lfm dev  %s  %s  ·  %s  ·  started %s  ·  last request %s  ·  %.1f MiB \
                    resident\n"
                   (Render.printable s.site) (Render.printable s.url) (A.Rpc.mode_name s.mode)
                   (date s.started) (date s.last)
                   (float s.resident /. 1048576.))
               devs)
        ^
        if devs = [] then ""
        else Printf.sprintf "  Total  %.1f MiB resident\n" (float total /. 1048576.)
      in
      print_report ~json ~strict:false ~body
        (Report.make "agent"
           ~findings:
             (A.State.faults ()
             @ List.map
                 (fun (s : A.Agent.status) ->
                   Rule.report Cli_rules.agent_selftest
                     (Printf.sprintf "The %s adapter fails its self-test." s.harness.name)
                     ~fix:"Report this to lfm; the harness may have changed its hook format.")
                 broken)
           ~headline:
             (Printf.sprintf "%d of %d harnesses hooked"
                (List.length (List.filter (fun (s : A.Agent.status) -> s.hooked) all))
                (List.length all))
           ~data:
             [
               ("devs", `List (List.map A.Rpc.info devs));
               ("totalResidentBytes", `Int total);
               ( "harnesses",
                 `List
                   (List.map
                      (fun (s : A.Agent.status) ->
                        `Assoc
                          [
                            ("id", `String s.harness.id);
                            ("onMachine", `Bool s.on_machine);
                            ("hooked", `Bool s.hooked);
                            ("selftest", `Bool s.works);
                          ])
                      all) );
             ]
           ~next:"run lfm agent attach to hook the harnesses on this machine")
  | Wait -> (
      let dir = match p.positionals with d :: _ -> d | [] -> Sys.getcwd () in
      match A.Hook.root_of (Fs.absolute dir) with
      | None ->
          print_report ~json ~strict:false
            (Report.make "agent"
               ~findings:
                 [
                   Rule.report Cli_rules.usage
                     (dir ^ " is in no lfm site or page.")
                     ~fix:"Run it inside a site or page.";
                 ]
               ~next:"run lfm agent wait inside a site")
      | Some root -> (
          match A.Agent.wait root with
          | Some event ->
              print_report ~json ~strict:false
                (Report.make "agent" ~headline:"a new verdict"
                   ~data:[ ("event", event) ]
                   ~next:"run lfm compile for the findings")
          | None -> 1))
