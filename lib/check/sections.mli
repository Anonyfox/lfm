(** The page's content sections: the outermost [<section>]s inside [<main>] (or [<body>]); without
    any, the main content grouped at each h1 and h2. Navigation, footers and templates are not
    content. Several rules ask which section an element is in (the first section is the first
    screen) and what each section holds. *)

type section = { el : int; heading : string }
type t = { list : section array; of_el : int array  (** Each element's section, or [-1]. *) }

val fact : t Ctx.Fact.t
