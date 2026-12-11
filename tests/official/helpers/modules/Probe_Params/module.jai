// Imported by module_parameters.jai by name, with -import_dir pointing at helpers/modules.
#module_parameters(PROBE_FLAG := false, PROBE_LEVEL := 1);

probe_params :: () -> flag: bool, level: int { return PROBE_FLAG, PROBE_LEVEL; }
