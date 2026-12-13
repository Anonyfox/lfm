(* The formula layer's cost for a workbook of 3,000 formulas: a 500-row log with four computed
   columns (an IF chain, a tax, the month, a running total), an INDEX/MATCH lookup per row, and a
   report of SUMIFS per category and month with COUNTIFS and AVERAGEIFS beside them. The spec's
   budget is the whole workbook evaluated, written and checked under 30 ms (spreadsheet.md 9).

     sheet_loop [runs] *)
open Lfm_spreadsheet

let rows = 500
let cats = Array.init 20 (fun i -> Printf.sprintf "Category %d" (i + 1))

let sources () =
  let f = ref [] in
  let add sheet col row src = f := (sheet, col, row, src) :: !f in
  for r = 2 to rows + 1 do
    add "Log" 4 r
      (Printf.sprintf {|=IF(B%d>100,"big",IF(B%d>50,"mid",IF(B%d>0,"small","none")))|} r r r);
    add "Log" 5 r (Printf.sprintf "=ROUND(B%d*1.19,2)" r);
    add "Log" 6 r (Printf.sprintf "=MONTH(C%d)" r);
    add "Log" 7 r (if r = 2 then "=B2" else Printf.sprintf "=G%d+B%d" (r - 1) r);
    add "Log" 8 r
      (Printf.sprintf "=IFERROR(INDEX(Cats!$B$1:$B$20,MATCH(A%d,Cats!$A$1:$A$20,0)),0)" r)
  done;
  Array.iteri
    (fun i _ ->
      let r = i + 2 in
      for m = 1 to 12 do
        add "Report" (m + 1) r
          (Printf.sprintf "=SUMIFS(Log!$B$2:$B$501,Log!$A$2:$A$501,$A%d,Log!$F$2:$F$501,%d)" r m)
      done;
      add "Report" 14 r (Printf.sprintf "=COUNTIFS(Log!$A$2:$A$501,$A%d)" r);
      add "Report" 15 r
        (Printf.sprintf "=IFERROR(AVERAGEIFS(Log!$B$2:$B$501,Log!$A$2:$A$501,$A%d),0)" r);
      add "Report" 16 r (Printf.sprintf "=SUM(B%d:M%d)" r r))
    cats;
  (* Fill to 3,000 with per-row checks, as a tracker's status column has. *)
  let n = List.length !f in
  for k = 0 to 3000 - n - 1 do
    let r = 2 + (k mod rows) in
    add "Log" (9 + (k / rows)) r (Printf.sprintf {|=IF(AND(B%d>0,H%d>0),B%d/H%d,"")|} r r r r)
  done;
  List.rev !f

let constants () =
  let t = Hashtbl.create 4096 in
  for r = 2 to rows + 1 do
    Hashtbl.replace t ("Log", 1, r) (Value.Text cats.(r * 7 mod 20));
    Hashtbl.replace t ("Log", 2, r) (Value.Number (float ((r * 37 mod 200) - 20)));
    Hashtbl.replace t ("Log", 3, r) (Value.Number (float (46023 + (r * 3 mod 365))))
  done;
  Array.iteri
    (fun i c ->
      Hashtbl.replace t ("Cats", 1, i + 1) (Value.Text c);
      Hashtbl.replace t ("Cats", 2, i + 1) (Value.Number (float (100 * (i + 1))));
      Hashtbl.replace t ("Report", 1, i + 2) (Value.Text c))
    cats;
  t

let () =
  let runs = match Sys.argv with [| _; n |] -> int_of_string n | _ -> 50 in
  let srcs = sources () and consts = constants () in
  let time f =
    let best = ref infinity and total = ref 0. in
    for _ = 1 to runs do
      let t = Unix.gettimeofday () in
      f ();
      let d = Unix.gettimeofday () -. t in
      best := min !best d;
      total := !total +. d
    done;
    (!best *. 1000., !total *. 1000. /. float runs)
  in
  let parse () =
    List.map (fun (s, c, r, src) -> ((s, c, r), Result.get_ok (Parse.parse src))) srcs
  in
  let parsed = parse () in
  let evaluate parsed =
    let cells = Hashtbl.create 4096 in
    Hashtbl.iter (fun k v -> Hashtbl.replace cells k (Book.Const v)) consts;
    List.iter (fun (k, n) -> Hashtbl.replace cells k (Book.Formula n)) parsed;
    let keep sheet _ r1 _ r2 = sheet = "Log" && r1 = 2 && r2 = rows + 1 in
    let b =
      Book.create ~keep ~today:46314 ~sheets:[ "Log"; "Cats"; "Report" ] (fun s c r ->
          Option.value (Hashtbl.find_opt cells (s, c, r)) ~default:Book.Empty)
    in
    List.iter (fun ((s, c, r), _) -> ignore (Book.value b s c r)) parsed;
    b
  in
  let b = evaluate parsed in
  let errors =
    List.length
      (List.filter
         (fun ((s, c, r), _) -> match Book.value b s c r with Value.Error _ -> true | _ -> false)
         parsed)
  in
  let pb, pm = time (fun () -> ignore (parse ())) in
  let eb, em = time (fun () -> ignore (evaluate parsed)) in
  let ab, am = time (fun () -> ignore (evaluate (parse ()))) in
  let pr, pp = time (fun () -> List.iter (fun (_, n) -> ignore (Print.formula n)) parsed) in
  Printf.printf "%d formulas (%d errors), best/mean of %d runs:\n" (List.length srcs) errors runs;
  Printf.printf "  parse      %6.2f / %6.2f ms\n" pb pm;
  Printf.printf "  print      %6.2f / %6.2f ms\n" pr pp;
  Printf.printf "  evaluate   %6.2f / %6.2f ms\n" eb em;
  Printf.printf "  both       %6.2f / %6.2f ms\n" ab am
