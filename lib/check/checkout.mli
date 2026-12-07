(** Checkout links as Stripe serves them. No destination is ever fetched: what is judged is the URL
    itself. Payment Link parameters are judged on Stripe's own hosts only; a custom domain may be
    Stripe's too, so only the general URL rules apply there. *)

val stripe_host : string -> bool
(** [buy.stripe.com], [book.stripe.com], [donate.stripe.com], [checkout.stripe.com]. *)

val identity : string -> string option
(** What makes two checkout links the same destination: the https URL without query and fragment
    (paths, trailing slashes and the test-mode prefix stay as they are); [None] for anything else.
*)

val placeholder : string -> bool
(** A stand-in: a template marker, an example.com host, or TODO, XXX, REPLACE, CHANGEME, YOUR_. *)

type finding = { error : bool; message : string; fix : string }

val check : string -> finding list
(** What is wrong with a checkout link: not public https, a Stripe API or Dashboard URL, a Checkout
    Session URL, a test-mode link, an unexpected path, and query parameters Stripe drops or rejects.
    Parameter values are never printed. *)
