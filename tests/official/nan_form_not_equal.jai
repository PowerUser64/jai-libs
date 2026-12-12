// Question: is `x != y` with a NaN true in each place? As a value it was false in round 8.
ID     :: "nan_form_not_equal";
FORM   :: "x != y";
WANTED :: "111011";  // for (nan, 1), (1, nan), (nan, nan), (1, 1), (1, 2), (-1, 1)
#load "helpers/nan_forms.jai";
#run,stallable ask_form();
main :: () {}
