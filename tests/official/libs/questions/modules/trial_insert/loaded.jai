// Loaded by the text that insert_load.jai inserts, as audio-plugin's export files are.
Trial_Insert :: #import "trial_insert";
#program_export
trial_exported :: (value: s32) -> s32 #c_call {
    result: s32;
    fresh: #Context;
    push_context fresh { result = Trial_Insert.half_of(value) + TRIAL_TYPE.EXTRA; }
    return result;
}
