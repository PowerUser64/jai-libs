// Question: is `!(x == x && x > 0)` true for a NaN in each place? This is how the libraries refuse a setting. Round 10 showed it to be right in an if: a control.
ID     :: "nan_form_not_guarded";
FORM   :: "!(x == x && x > 0)";
WANTED :: "101001";  // for (nan, 1), (1, nan), (nan, nan), (1, 1), (1, 2), (-1, 1)
#load "helpers/nan_forms.jai";
#run,stallable ask_form();
main :: () {}
