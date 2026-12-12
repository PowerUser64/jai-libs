// Only the search for scripts that can reach the network, which check.jai runs too. It needs git, and no network or archives. Give it an
// empty scratch folder, by its absolute path. From the repository's root:
//   jaic tests/submodule/network.jai -exe .build/network_check && .build/network_check <scratch folder>
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
#load "checks.jai";
#load "network_search.jai";

main :: () {
    args := get_command_line_arguments();
    if args.count != 2 { print("usage: network_check <empty scratch folder>\n"); exit(2); }
    top := run(".", "git", "rev-parse", "--show-toplevel");
    if !top.ok { print("run this in the repository: %\n", top.output); exit(2); }
    no_other_network_path(trim(top.output), args[1]);
    if failures { print("\n% FAILED\n", failures); exit(1); }
    print("\nALL PASSED\n");
}
