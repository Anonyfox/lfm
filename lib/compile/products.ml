(* A bundle depends on its page's products, plus just the products it asked other pages for.
   A missing product counts too. Product values can contain functions, so compare by identity. *)
open Lfm_base
module D = Lfm_deliver

let bundles = Stage.create ()

let all ~paths ~own ~find (ctx : D.Context.t) =
  let equal (inputs, a) (old, b) = compare inputs old = 0 && List.equal ( == ) a b in
  let valid_value (_, reads) =
    List.for_all (fun (path, id, value) -> Option.equal ( == ) (find path id) value) reads
  in
  let input = ((ctx.config, ctx.path, ctx.base, ctx.served, paths), own) in
  fst
    (Stage.get_with_files ~equal ~valid_value bundles ctx.dir input (fun () ->
         let reads = ref [] in
         let find path id =
           let value = find path id in
           reads := (path, id, value) :: !reads;
           value
         in
         let value =
           Prof.tally "deliverable bundle" (fun () -> Lfm_bundle.Bundle.all ~own ~find ctx)
         in
         (value, !reads)))
