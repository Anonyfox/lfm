(** Syllables by vowel groups, as Go lfm counted them for readability formulas (Flesch, Amstad,
    Wiener Sachtextformel, Fernández-Huerta, Douma, Pisarek): good enough for bands, not for
    hyphenation (that is hypher's job, at layout). *)

val count : lang:string -> string -> int
(** At least 1 for any word. German, French, Dutch and Polish count each vowel or diphthong
    ("Bau-er", "beau-té"); English, Spanish, Italian, Portuguese and other languages count runs of
    vowels, and English drops a silent final e ("make", not "table"). *)
