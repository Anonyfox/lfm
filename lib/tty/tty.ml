type caps = { color : bool; links : bool }

let plain = { color = false; links = false }

let detect fd =
  let tty = try Unix.isatty fd with Unix.Unix_error _ -> false in
  let term = Option.value ~default:"" (Sys.getenv_opt "TERM") in
  let no_color = match Sys.getenv_opt "NO_COLOR" with Some s -> s <> "" | None -> false in
  let usable = tty && term <> "dumb" && term <> "" in
  { color = usable && not no_color; links = usable }

type style = Bold | Dim | Red | Yellow | Green

let code = function Bold -> "1" | Dim -> "2" | Red -> "31" | Yellow -> "33" | Green -> "32"
let styled caps st s = if caps.color then "\027[" ^ code st ^ "m" ^ s ^ "\027[0m" else s
let link caps ~url s = if caps.links then "\027]8;;" ^ url ^ "\027\\" ^ s ^ "\027]8;;\027\\" else s

let%test "plain output carries no escape codes" =
  styled plain Red "x" = "x" && link plain ~url:"file:///a" "a" = "a"
