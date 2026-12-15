open Jinja_tree

(* Reads of a page value that the new config holds elsewhere: a renamed data key, and Go's
   commerce.offers, which is lfm's offers. *)
let rec renamed_ex ?(details = []) r e =
  let f = renamed_ex ~details r in
  match e with
  | A (A (V "page", "commerce"), "offers") -> A (V "page", "offers")
  | A (V "page", k) when List.mem_assoc k r -> A (V "page", List.assoc k r)
  | A (e, k) -> (
      match f e with
      | A (A (V "page", "offers"), o) when List.mem (o, k) details ->
          A (A (A (V "page", "offerDetails"), o), k)
      | e -> A (e, k))
  | I (e, k) -> I (f e, f k)
  | Sl (e, a, b) -> Sl (f e, Option.map f a, Option.map f b)
  | M kvs -> M (List.map (fun (k, v) -> (k, f v)) kvs)
  | Bin (op, a, b) -> Bin (op, f a, f b)
  | Not e -> Not (f e)
  | Cond (c, a, b) -> Cond (f c, f a, f b)
  | Flt (e, n, args) -> Flt (f e, n, List.map f args)
  | Call (n, kw) -> Call (n, List.map (fun (k, v) -> (k, f v)) kw)
  | Fn (n, args, kw) -> Fn (n, List.map f args, List.map (fun (k, v) -> (k, f v)) kw)
  | Defined e -> Defined (f e)
  | V _ | S _ | N _ | B _ | Null -> e

let rec renamed ?(details = []) r nodes =
  let renamed_ex = renamed_ex ~details and renamed = renamed ~details in
  List.map
    (function
      | T s -> T s
      | P e -> P (renamed_ex r e)
      | Set (n, e) -> Set (n, renamed_ex r e)
      | Com c -> Com c
      | If (bs, el) ->
          If (List.map (fun (c, b) -> (renamed_ex r c, renamed r b)) bs, Option.map (renamed r) el)
      | For (v, it, b, el) -> For (v, renamed_ex r it, renamed r b, Option.map (renamed r) el))
    nodes

(* Values Go had at hand when it ran: a field of a literal dict is that value, or nothing (Go's
   zero for a missing key); a block on a literal condition is the branch it takes. lfm checks every
   branch, so a field read on a literal that the branch never reaches would not pass. *)
let rec folded_ex e =
  match e with
  | A (e', k) -> (
      match folded_ex e' with
      | M kvs -> ( match List.assoc_opt k kvs with Some v -> folded_ex v | None -> Null)
      | e' -> A (e', k))
  | I (e', S k) -> folded_ex (A (e', k))
  | I (e', k) -> I (folded_ex e', folded_ex k)
  | M kvs -> M (List.map (fun (k, v) -> (k, folded_ex v)) kvs)
  | Bin (op, a, b) -> Bin (op, folded_ex a, folded_ex b)
  | Not e -> Not (folded_ex e)
  | Cond (c, a, b) -> Cond (folded_ex c, folded_ex a, folded_ex b)
  | Flt (e, n, args) -> Flt (folded_ex e, n, List.map folded_ex args)
  | Call (n, kw) -> Call (n, List.map (fun (k, v) -> (k, folded_ex v)) kw)
  | Fn (n, args, kw) -> Fn (n, List.map folded_ex args, List.map (fun (k, v) -> (k, folded_ex v)) kw)
  | Sl (e, a, b) -> Sl (folded_ex e, a, b)
  | Defined e -> Defined (folded_ex e)
  | V _ | S _ | N _ | B _ | Null -> e

(* A literal's truth as Go and Jinja agree on it; [None] for anything computed. *)
let literal_truth = function
  | S s -> Some (s <> "")
  | B b -> Some b
  | Null -> Some false
  | N n -> Some (float_of_string_opt n <> Some 0.)
  | M kvs -> Some (kvs <> [])
  | _ -> None

let rec folded nodes =
  List.concat_map
    (function
      | P e -> [ P (folded_ex e) ]
      | Set (n, e) -> [ Set (n, folded_ex e) ]
      | (T _ | Com _) as n -> [ n ]
      | For (v, it, b, el) -> [ For (v, folded_ex it, folded b, Option.map folded el) ]
      | If (bs, el) -> (
          let rec pick = function
            | [] -> ( match el with Some e -> `Taken (folded e) | None -> `Taken [])
            | (c, b) :: rest -> (
                let c = folded_ex c in
                match literal_truth c with
                | Some true -> `Taken (folded b)
                | Some false -> pick rest
                | None ->
                    `Open ((c, folded b) :: List.map (fun (c, b) -> (folded_ex c, folded b)) rest))
          in
          match pick bs with `Taken body -> body | `Open bs -> [ If (bs, Option.map folded el) ]))
    nodes

(* Go's and and or return an operand; lfm's are conditions only. In a condition they stay; where a
   value is wanted, or is [a if a else b] and and is [b if a else a]: what Go returns. *)
let rec cond_ex e =
  match e with
  | Bin ((("and" | "or") as op), a, b) -> Bin (op, cond_ex a, cond_ex b)
  | Not e -> Not (cond_ex e)
  | e -> value_ex e

and value_ex e =
  let v = value_ex in
  match e with
  | Bin ("or", a, b) ->
      let a = v a in
      Cond (a, a, v b)
  | Bin ("and", a, b) ->
      let a = v a in
      Cond (a, v b, a)
  | Bin (op, a, b) -> Bin (op, v a, v b)
  | Not e -> Not (cond_ex e)
  | Cond (c, a, b) -> Cond (cond_ex c, v a, v b)
  | A (e, k) -> A (v e, k)
  | I (e, k) -> I (v e, v k)
  | Sl (e, a, b) -> Sl (v e, Option.map v a, Option.map v b)
  | M kvs -> M (List.map (fun (k, x) -> (k, v x)) kvs)
  | Flt (e, n, args) -> Flt (v e, n, List.map v args)
  | Call (n, kw) -> Call (n, List.map (fun (k, x) -> (k, v x)) kw)
  | Fn (n, args, kw) -> Fn (n, List.map v args, List.map (fun (k, x) -> (k, v x)) kw)
  | Defined e -> Defined (v e)
  | V _ | S _ | N _ | B _ | Null -> e

let rec operands nodes =
  List.map
    (function
      | P e -> P (value_ex e)
      | Set (n, e) -> Set (n, value_ex e)
      | (T _ | Com _) as n -> n
      | For (vs, it, b, el) -> For (vs, value_ex it, operands b, Option.map operands el)
      | If (bs, el) ->
          If (List.map (fun (c, b) -> (cond_ex c, operands b)) bs, Option.map operands el))
    nodes

(* An element chosen by a condition, closed by the same condition later:
   {{if c}}<span>{{else}}<a href>{{end}} … {{if c}}</span>{{else}}</a>{{end}}. lfm's blocks hold
   whole elements, so the two blocks become one, with what lies between written into each
   branch. *)
(* Text that is end tags only, such as "</span>" or "</b></a>". *)
let end_tags t =
  let t = String.trim t and n = ref 0 in
  let len = String.length t in
  let rec go i =
    if i >= len then !n > 0
    else if i + 2 < len && t.[i] = '<' && t.[i + 1] = '/' then
      match String.index_from_opt t i '>' with
      | Some k
        when k > i + 2
             && String.for_all
                  (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' -> true | _ -> false)
                  (String.sub t (i + 2) (k - i - 2)) ->
          incr n;
          go (k + 1)
      | _ -> false
    else false
  in
  go 0

let only_end_tags body = body <> [] && List.for_all (function T t -> end_tags t | _ -> false) body

let rec joined nodes =
  let rec go = function
    | [] -> []
    | If (bs, el) :: rest -> (
        let conds = List.map fst bs in
        (* Without an else, Go wrote nothing there: the close has no else either. *)
        let closes el2 =
          match (el, el2) with
          | None, None -> true
          | Some _, Some e2 -> only_end_tags e2
          | _ -> false
        in
        let rec find middle = function
          | If (bs2, el2) :: after
            when List.map fst bs2 = conds
                 && List.for_all (fun (_, b) -> only_end_tags b) bs2
                 && closes el2 ->
              Some (List.rev middle, bs2, el2, after)
          | n :: after -> find (n :: middle) after
          | [] -> None
        in
        let opens = not (List.for_all (fun (_, b) -> only_end_tags b) bs) in
        match if opens then find [] rest else None with
        | Some (middle, bs2, el2, after) ->
            let middle = joined middle in
            let else_ =
              match (el, el2) with
              | Some e, Some e2 -> Some (joined e @ middle @ e2)
              | _ -> Some middle
            in
            If (List.map2 (fun (c, b) (_, b2) -> (c, joined b @ middle @ b2)) bs bs2, else_)
            :: go after
        | None -> If (List.map (fun (c, b) -> (c, joined b)) bs, Option.map joined el) :: go rest)
    | For (v, it, b, el) :: rest -> For (v, it, joined b, Option.map joined el) :: go rest
    | n :: rest -> n :: go rest
  in
  go nodes
