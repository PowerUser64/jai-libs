// Imported by diff_module_params_if_jacket_form.jai: #module_parameters inside #if (claimed difference 9.1).
#if true {
    #module_parameters(PROBE_FLAG := false, PROBE_LEVEL := 1);
}

probe_params :: () -> flag: bool, level: int { return PROBE_FLAG, PROBE_LEVEL; }
