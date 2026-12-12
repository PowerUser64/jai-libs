// Question: is `x < y` with a NaN false in each place? Round 9 showed it to be right as a condition, and round 8 wrong as a value: a control.
ID     :: "nan_form_less";
FORM   :: "x < y";
WANTED :: "000011";  // for (nan, 1), (1, nan), (nan, nan), (1, 1), (1, 2), (-1, 1)
#load "helpers/nan_forms.jai";
#run,stallable ask_form();
main :: () {}
