module Pages = Set.Make (String)

type priority = Waiting | Browser | Other
type retries = (string, int) Hashtbl.t

let retries () = Hashtbl.create 8

type rendered = (string, string) Hashtbl.t

type t = {
  previous : rendered option;
  rendered : rendered;
  mutable changed : string list;
  attempts : retries;
  grant : unit -> int;
  rank : unit -> string -> priority;
  invalid : Pages.t Atomic.t;
  pending : Pages.t option Atomic.t;
}

exception Stale

let create ?previous ?(grant = Domain.recommended_domain_count) attempts ~rank =
  {
    previous;
    rendered = Hashtbl.create 128;
    changed = [];
    attempts;
    grant;
    rank;
    invalid = Atomic.make Pages.empty;
    pending = Atomic.make None;
  }

(* Borrow the serialisation stage's strings. An early error may arrive
   before hints and critical CSS have produced the final paint inputs. *)
let rendered t = t.rendered
let changed t = t.changed

let page t path html =
  Hashtbl.replace t.rendered path html;
  if Option.bind t.previous (fun table -> Hashtbl.find_opt table path) <> Some html then
    t.changed <- path :: t.changed

let invalidate t paths =
  let paths = List.filter (fun p -> Hashtbl.find_opt t.attempts p <> Some 2) paths in
  Atomic.set t.invalid (List.fold_left (fun s p -> Pages.add p s) (Atomic.get t.invalid) paths)

let cancelled t = Pages.elements (Atomic.get t.invalid)

let retry t =
  List.iter
    (fun p ->
      Hashtbl.replace t.attempts p (1 + Option.value ~default:0 (Hashtbl.find_opt t.attempts p)))
    (cancelled t)

let changing t = Hashtbl.fold (fun path n acc -> if n = 2 then path :: acc else acc) t.attempts []
let stale t path = Pages.mem path (Atomic.get t.invalid)
let check t = if not (Pages.is_empty (Atomic.get t.invalid)) then raise Stale
let pending t paths = Atomic.set t.pending (Some (Pages.of_list paths))
let remaining t = Option.map Pages.elements (Atomic.get t.pending)

let rec finished t path =
  let old = Atomic.get t.pending in
  if not (Atomic.compare_and_set t.pending old (Option.map (Pages.remove path) old)) then
    finished t path

(* The native engine accepts a batch. Keep enough work for all cores, without
   tying up a site behind one call or keeping all its documents at once. *)
let batches t ~path run misses =
  pending t (List.map path misses);
  let fresh x = not (Pages.mem (path x) (Atomic.get t.invalid)) in
  let rec loop acc xs =
    match List.filter fresh xs with
    | [] ->
        check t;
        List.rev acc
    | rest ->
        let n = t.grant () in
        let width = if n < Domain.recommended_domain_count () then 2 * n else 4 * n in
        let rank = t.rank () in
        let priority x = rank (path x) in
        let best = List.fold_left (fun p x -> min p (priority x)) Other rest in
        let slots = ref (if acc = [] && best = Waiting then n else width) in
        let batch, later =
          List.partition
            (fun x ->
              if !slots > 0 && priority x = best then (
                decr slots;
                true)
              else false)
            rest
        in
        let checkpoint () = if not (List.exists fresh batch) then raise Stale in
        let acc = match run ~checkpoint batch with v -> v :: acc | exception Stale -> acc in
        loop acc later
  in
  loop [] misses

let%test "waiting pages precede open pages, a stale batch leaves unrelated work running" =
  let rank () = function "a" -> Waiting | "b" -> Browser | _ -> Other in
  let t = create (retries ()) ~rank and seen = ref [] in
  let run ~checkpoint batch =
    if batch = [ "a" ] then invalidate t [ "a"; "d" ];
    checkpoint ();
    seen := batch :: !seen
  in
  match batches t ~path:Fun.id run [ "c"; "b"; "d"; "a" ] with
  | exception Stale -> !seen = [ [ "c" ]; [ "b" ] ]
  | _ -> false

let%test "after two cancellations finish this page, not another stale page, and reset next run" =
  let attempts = retries () in
  let start attempts = create attempts ~rank:(fun () _ -> Other) in
  let cancel () =
    let t = start attempts in
    invalidate t [ "a" ];
    invalidate t [ "a" ];
    retry t;
    cancelled t
  in
  let first = cancel () in
  let second = cancel () in
  let third = start attempts in
  invalidate third [ "a"; "b" ];
  let next = start (retries ()) in
  invalidate next [ "a" ];
  first = [ "a" ] && second = [ "a" ]
  && changing third = [ "a" ]
  && cancelled third = [ "b" ]
  && cancelled next = [ "a" ]
