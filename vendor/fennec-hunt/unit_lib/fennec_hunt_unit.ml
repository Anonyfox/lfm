(* Inline unit tests — the third hunt layer.

   Mirrors Http's output style (same caps/color/glyph, same check-per-line format) so the
   three layers look and feel like one tool. The registry is a global mutable list; tests
   register as module-init side effects and run in registration order (reversed at run-time
   since prepend is O(1)). Thread-safety is not required — one runner per library, sequential. *)

(* ═══════════════════════════════════════════════════════════════════════════════════════ *)
(*  Capabilities (self-contained — no dep on the main hunt library)                       *)
(* ═══════════════════════════════════════════════════════════════════════════════════════ *)

let getenv k = match Sys.getenv_opt k with Some "" | None -> None | s -> s
let truthy = function Some v -> v <> "0" && String.lowercase_ascii v <> "false" | None -> false

type caps = { color : bool; unicode : bool }

let detect_caps () : caps =
  let isatty = try Unix.isatty Unix.stdout with _ -> false in
  let term = Option.value ~default:"" (getenv "TERM") in
  let dumb = term = "dumb" in
  let color =
    if getenv "NO_COLOR" <> None then false
    else if truthy (getenv "FORCE_COLOR") || truthy (getenv "CLICOLOR_FORCE") then true
    else isatty && not dumb && term <> ""
  in
  let lc = Option.value ~default:"" (getenv "LC_ALL") ^ Option.value ~default:"" (getenv "LC_CTYPE") ^ Option.value ~default:"" (getenv "LANG") in
  let has_sub hay needle = let hl = String.length hay and nl = String.length needle in
    let rec go i = i + nl <= hl && (String.sub hay i nl = needle || go (i + 1)) in nl = 0 || go 0 in
  let unicode = (not dumb) && (not (truthy (getenv "FENNEC_HUNT_ASCII"))) && has_sub (String.lowercase_ascii lc) "utf" in
  { color; unicode }

let caps = lazy (detect_caps ())
let color code s = if (Lazy.force caps).color then "\027[" ^ code ^ "m" ^ s ^ "\027[0m" else s
let glyph uni ascii = if (Lazy.force caps).unicode then uni else ascii

(* ═══════════════════════════════════════════════════════════════════════════════════════ *)
(*  Registration                                                                          *)
(* ═══════════════════════════════════════════════════════════════════════════════════════ *)

type entry = {
  name : string;
  file : string;  (* "" when registered without location *)
  line : int;     (* 0 when unknown *)
  body : unit -> unit;  (* raises on failure *)
}

let registered : entry list ref = ref []

let add e = registered := e :: !registered

let test name body =
  add { name; file = ""; line = 0; body = (fun () -> if not (body ()) then failwith ("test failed: " ^ name)) }

let test_unit name body =
  add { name; file = ""; line = 0; body }

let test_loc ~name ~file ~line body =
  add { name; file; line; body = (fun () -> if not (body ()) then failwith ("test failed: " ^ name)) }

let test_unit_loc ~name ~file ~line body =
  add { name; file; line; body }

(* ═══════════════════════════════════════════════════════════════════════════════════════ *)
(*  Assertion helpers (for use inside test bodies)                                         *)
(* ═══════════════════════════════════════════════════════════════════════════════════════ *)

exception Check_failed of string

let check name cond =
  if not cond then raise (Check_failed (Printf.sprintf "check failed: %s" name))

let check_eq name ~expected ~got =
  if expected <> got then
    raise (Check_failed (Printf.sprintf "%s\n     expected: %s\n     got:      %s" name expected got))

(* ═══════════════════════════════════════════════════════════════════════════════════════ *)
(*  Test helpers                                                                          *)
(* ═══════════════════════════════════════════════════════════════════════════════════════ *)

(* substring search — self-contained, no fennec-hunt dep. Allocation-free (compares char-by-char rather
   than cutting a [String.sub] at every position), so it stays cheap even on a multi-MB haystack such as
   a release binary — which is why the `fennec release` prod-lean scan reuses it. *)
let contains hay needle =
  let hl = String.length hay and nl = String.length needle in
  if nl = 0 then true
  else
    let rec matches i j = j = nl || (hay.[i + j] = needle.[j] && matches i (j + 1)) in
    let rec go i = i + nl <= hl && (matches i 0 || go (i + 1)) in
    go 0

let str_contains = contains

(* ═══════════════════════════════════════════════════════════════════════════════════════ *)
(*  --grep filter (same semantics as Http and Browser: substring on the test name)         *)
(* ═══════════════════════════════════════════════════════════════════════════════════════ *)

let grep =
  lazy
    (let rec scan = function
       | "--grep" :: v :: _ -> Some v
       | _ :: r -> scan r
       | [] -> None
     in
     match Array.to_list Sys.argv with _ :: rest -> scan rest | [] -> None)

let selected name = match Lazy.force grep with None -> true | Some g -> contains name g

(* ═══════════════════════════════════════════════════════════════════════════════════════ *)
(*  Execution                                                                             *)
(* ═══════════════════════════════════════════════════════════════════════════════════════ *)

let count () = List.length !registered

let loc_str e =
  if e.file = "" then "" else Printf.sprintf " %s(%s:%d)%s" (color "2" "") e.file e.line (color "0" "")

(* [in_roots roots file]: with no roots, everything is in scope; otherwise the file must match one of
   the path fragments. Substring (not strict prefix) so it works whether [file] is workspace-relative
   (dune's usual [pos_fname]) or absolute. A test registered without a location (file = "") is out of
   scope under any non-empty roots — scoped runs are for located inline tests. *)
let in_roots roots file =
  match roots with
  | [] -> true
  (* lfm: a root is a workspace-relative folder, as dune names test files: matched as a prefix, so
     lib/par/ never also matches vendor/x/lib/par/. *)
  | rs -> List.exists (fun r -> String.length file >= String.length r && String.sub file 0 (String.length r) = r) rs

(* lfm: every test has a time budget (LFM_TEST_BUDGET_MS, default 50 ms). A test that needs more says so
   in its name, with its own budget and a reason: [let%test "parses a 200-page book [budget 300ms: real
   corpus]" = ...]. A test over budget fails: a slow test is a naive test (rewrite/design.md, C9).
   One wall-clock sample is noisy when dune runs every library's tests at once, so a passing test over
   budget runs once more and is judged by its faster run: a test that is slow, sleeps included, is
   slow both times. *)
external runnable_ns : unit -> int64 = "fennec_runnable_ns"

let default_budget_ms =
  match Sys.getenv_opt "LFM_TEST_BUDGET_MS" with
  | Some v -> (match float_of_string_opt v with Some f when f > 0. -> f | _ -> 50.)
  | None -> 50.

let budget_of name =
  match String.index_opt name '[' with
  | None -> default_budget_ms
  | Some i ->
    let tag = String.sub name i (String.length name - i) in
    (try Scanf.sscanf tag "[budget %fms:%s@]" (fun ms _reason -> ms) with _ -> default_budget_ms)

let verbose = lazy (Array.exists (fun a -> a = "--verbose") Sys.argv)

(* lfm: a per-library runner runs from _build/default/<library folder>, and its registry also holds
   every dependency's tests. Running only the library's own keeps each test run once and lets a test
   find fixtures beside its source. *)
let layout () =
  (* _build/default/<dir>, or _build/.sandbox/<hash>/default/<dir> when dune sandboxes the run; any
     build folder named _build... (dune's --build-dir, as CI's _build-release). *)
  let cwd = Sys.getcwd () in
  let n = String.length cwd in
  let rec find k from =
    let m = String.length k in
    if from + m > n then None else if String.sub cwd from m = k then Some (from + m) else find k (from + 1)
  in
  match find "/_build" 0 with
  | None -> None
  | Some k ->
    match String.index_from_opt cwd k '/', find "/default/" k with
    | Some stop, Some i -> Some (String.sub cwd 0 stop, String.sub cwd i (n - i) ^ "/")
    | _ -> None

let own_roots () = match layout () with Some (_, dir) -> [dir] | None -> []

(* lfm: runnable wait misses contention while actually running (in particular, a test moved to
   an efficiency core). Keep the first samples parallel but take the existing second sample
   alone. The runners in all dune sandboxes share one file in the build directory.
   Byte zero admits new tests. A retry closes it before waiting for the current tests to finish,
   so a stream of new readers cannot starve the writer. Waiting happens outside the timer. *)
let with_timing_lock f =
  match layout () with
  | None -> f (fun _ test -> test ())
  | Some (build, _) ->
    let file = Filename.concat build ".fennec-timing" in
    let fd = Unix.openfile file [Unix.O_CREAT; Unix.O_RDWR; Unix.O_CLOEXEC] 0o600 in
    Fun.protect ~finally:(fun () -> Unix.close fd) @@ fun () ->
    let lock = Unix.lockf fd in
    let sample mode test =
      (match mode with
       | `First -> lock Unix.F_RLOCK 0; lock Unix.F_ULOCK 1
       | `Retry -> lock Unix.F_LOCK 1; lock Unix.F_LOCK 0);
      Fun.protect ~finally:(fun () -> lock Unix.F_ULOCK 0) test
    in
    f sample

let run ?(roots = []) () =
  with_timing_lock @@ fun sample ->
  let tests = List.rev !registered |> List.filter (fun (e : entry) -> in_roots roots e.file) in
  let passed = ref 0 and failed = ref 0 and skipped = ref 0 in
  let timings = ref [] in
  let fail e ms detail =
    incr failed;
    Printf.printf "  %s  %s %s%s\n%!" (color "31" (glyph "✗" "FAIL")) e.name
      (color "2" (Printf.sprintf "(%.1fms)" ms)) (loc_str e);
    String.split_on_char '\n' detail |> List.iter (fun line -> Printf.printf "     %s\n%!" line)
  in
  let record e (outcome, ms) =
    timings := (ms, e) :: !timings;
    match outcome with
    | Error m -> fail e ms m
    | Ok () ->
      let budget = budget_of e.name in
      if ms > budget then
        fail e ms (Printf.sprintf "over its time budget: %.1f ms > %.0f ms. Make it fast, or give it its own budget with a reason: \"... [budget <n>ms: <why>]\"." ms budget)
      else begin
        incr passed;
        if Lazy.force verbose then
          Printf.printf "  %s  %s %s%s\n%!" (color "32" (glyph "✓" "ok")) e.name
            (color "2" (Printf.sprintf "(%.1fms)" ms)) (loc_str e)
      end
  in
  (* Do the rest of the library first. Two back-to-back samples can both land in
     the same burst of disk activity, even with no other test running. *)
  let retries = Queue.create () in
  List.iter (fun (e : entry) ->
    if not (selected e.name) then incr skipped
    else begin
      let timed () =
        let cpu () = let t = Unix.times () in t.tms_utime +. t.tms_stime in
        let t0 = Unix.gettimeofday () and c0 = cpu () and r0 = runnable_ns () in
        let outcome = match e.body () with () -> Ok () | exception (Check_failed m) -> Error m
          | exception exn -> Error (match exn with Failure m -> m | o -> Printexc.to_string o) in
        let wall = (Unix.gettimeofday () -. t0) *. 1000.0 in
        let used = (cpu () -. c0) *. 1000.0 in
        let waited = Int64.to_float (Int64.sub (runnable_ns ()) r0) /. 1e6 in
        (* lfm: the test's own time: its wall clock without the time its threads waited, runnable,
           while other processes had the CPUs (a loaded machine, dune running every library's
           tests at once). Never less than the CPU it used, nor more than the wall clock; its
           sleeps still count. *)
        (outcome, Float.min wall (Float.max (wall -. waited) used))
      in
      match sample `First timed with
      | Ok (), ms when ms > budget_of e.name ->
        Queue.add (fun () ->
          match sample `Retry timed with
          | Ok (), again -> record e (Ok (), Float.min ms again)
          | failed -> record e failed) retries
      | result -> record e result
    end)
    tests;
  Queue.iter (fun retry -> retry ()) retries;
  let total = List.fold_left (fun a (ms, _) -> a +. ms) 0. !timings in
  let slowest = List.sort (fun (a, _) (b, _) -> compare b a) !timings |> List.filteri (fun i _ -> i < 3) in
  let slow_note = match slowest with
    | [] -> ""
    | l -> " · slowest " ^ String.concat ", " (List.map (fun (ms, e) -> Printf.sprintf "%s %.1fms" e.name ms) l) in
  let skip_note = if !skipped > 0 then Printf.sprintf " · %d skipped" !skipped else "" in
  if !failed > 0 then
    Printf.printf "  %s%s\n%!" (color "31" (Printf.sprintf "%d of %d tests failed in %.1f ms" !failed (!failed + !passed) total)) (color "2" (skip_note ^ slow_note))
  else
    Printf.printf "  %s%s\n%!" (color "32" (Printf.sprintf "%d tests passed in %.1f ms" !passed total)) (color "2" (skip_note ^ slow_note));
  if !failed > 0 then 1 else 0
