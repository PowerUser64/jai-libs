// Question: is `x == x && x > 0` false for a NaN in each place? This is how the libraries accept a setting.
ID     :: "nan_form_guarded";
FORM   :: "x == x && x > 0";
WANTED :: "010110";  // for (nan, 1), (1, nan), (nan, nan), (1, 1), (1, 2), (-1, 1)
#load "helpers/nan_forms.jai";
#run,stallable ask_form();
main :: () {}
