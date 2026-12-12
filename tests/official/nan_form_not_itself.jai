// Question: is `!(x == x)` true for a NaN in each place? As a value it was right in round 8. `if !(x == x) return` is the last guard of a host's parameter values in audio-plugin, in every format.
ID     :: "nan_form_not_itself";
FORM   :: "!(x == x)";
WANTED :: "101000";  // for (nan, 1), (1, nan), (nan, nan), (1, 1), (1, 2), (-1, 1)
#load "helpers/nan_forms.jai";
#run,stallable ask_form();
main :: () {}
