// Question: is `x == y` with a NaN false in each place? Round 10 left it as the likely cause of a wrong check: `if got == want`.
ID     :: "nan_form_equal";
FORM   :: "x == y";
WANTED :: "000100";  // for (nan, 1), (1, nan), (nan, nan), (1, 1), (1, 2), (-1, 1)
#load "helpers/nan_forms.jai";
#run,stallable ask_form();
main :: () {}
