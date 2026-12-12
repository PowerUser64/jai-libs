// Question: is `!(x == x)` true for a NaN in each place? As a value it was right in round 8.
ID     :: "nan_form_not_itself";
FORM   :: "!(x == x)";
WANTED :: "101000";  // for (nan, 1), (1, nan), (nan, nan), (1, 1), (1, 2), (-1, 1)
#load "helpers/nan_forms.jai";
#run,stallable ask_form();
main :: () {}
