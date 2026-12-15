open Lfm_base
open Output
module R = Lfm_agent.Rpc
module Lock = Lfm_compile.Lock
module Dev = Lfm_dev.Dev

let serve ?(notify = ignore) ~json ~port ~open_ ~log root =
  match
    Lfm_par.run (fun par -> Dev.run ~ready:(fun () -> notify "+") ~par ~port ~open_ ~log root)
  with
  | Dev.Served code -> code
  | Dev.Failed why ->
      notify why;
      print_report ~json ~strict:false
        (Report.make "dev"
           ~findings:
             [
               Rule.report Lfm_compile.Compile_rules.failed why
                 ~fix:"Check the site and its .lfm/ folder, or pass --port 0.";
             ]
           ~next:"run lfm dev again")

(* The descriptor posix_spawn placed at 3. Check both its file and the kernel lock. *)
external descriptor : int -> Unix.file_descr = "%identity"

let detached root =
  let fd = descriptor 3 in
  let sent = ref false in
  let notify msg =
    if not !sent then (
      sent := true;
      let pipe = descriptor 4 in
      (try ignore (Unix.single_write_substring pipe msg 0 (min 4096 (String.length msg)))
       with Unix.Unix_error _ -> ());
      Unix.close pipe)
  in
  try
    if not (Lock.inherited ~root fd) then (
      notify "could not inherit the site lock";
      1)
    else
      Fun.protect
        ~finally:(fun () -> Unix.close fd)
        (fun () -> serve ~notify ~json:false ~port:8080 ~open_:false ~log:None root)
  with e ->
    notify (Printexc.to_string e);
    raise e

let stop ~json root =
  let stopped = match R.call root (R.request Stop) with Some Stopped -> true | _ -> false in
  let result = if stopped then Lock.with_lock ~timeout:60. ~root ignore else Ok () in
  match result with
  | Error e ->
      print_report ~json ~strict:false
        (failed "dev" (Lfm_compile.Compile.locked_out e).findings "run lfm agent status")
  | Ok () ->
      print_report ~json ~strict:false
        (Report.make "dev"
           ~headline:(if stopped then "lfm dev stopped" else "lfm dev is not running here")
           ~data:[ ("stopped", `Bool stopped) ]
           ~next:"run lfm dev to preview this site")

let terminal ~json ~port ~open_ root =
  let log =
    Lfm_tty.Log.create
      ~width:(fun () -> Lfm_native.Term.width Unix.stdout)
      ~out:(fun s ->
        quietly (fun () ->
            print_string s;
            flush stdout))
      (Lfm_tty.Tty.detect Unix.stdout)
  in
  let show line pins = Lfm_tty.Log.line log ~pin:pins line in
  let until = Unix.gettimeofday () +. 3. in
  let rec start () =
    match Lock.try_start ~root (fun _ -> serve ~json ~port ~open_ ~log:(Some log) root) with
    | Ok code -> code
    | Error (Busy _ as e) ->
        (if open_ then
           match R.call root (R.request Status) with
           | Some (Running s) -> Dev.open_browser s.url
           | _ -> ());
        if R.attach root ~show then 0
        else if Unix.gettimeofday () < until then (
          Unix.sleepf 0.01;
          start ())
        else failure e
    | Error e -> failure e
  and failure e =
    print_report ~json ~strict:false
      (failed "dev" (Lfm_compile.Compile.locked_out e).findings "run lfm agent status")
  in
  start ()

let run ~json (p : Args.parsed) =
  let dir = match p.positionals with d :: _ -> d | [] -> "." in
  let usage message fix =
    print_report ~json ~strict:false
      (Report.make "dev"
         ~findings:[ Rule.report Cli_rules.usage message ~fix ]
         ~next:"run lfm dev again")
  in
  let port = Option.value ~default:"8080" (Args.value p Spec.port) in
  match (int_of_string_opt port, Lfm_agent.Hook.root_of dir) with
  | Some n, Some root when n >= 0 && n < 65536 ->
      if Args.has p Spec.stop then stop ~json root
      else terminal ~json ~port:n ~open_:(Args.has p Spec.open_) root
  | _, None -> usage (dir ^ " is in no lfm site or page.") "Run it inside a site or page."
  | _ ->
      usage
        (Text.quote port ^ " is not a port.")
        "Give a number from 0 to 65535; 0 picks a free one."
