// What the test files use of Jacket's module of this name: reading one variable. Written for the kit.
#import "Basic";

// The variable's value, or "" if it isn't set. In permanent storage.
environment_variable :: (name: string) -> string {
    value := kit_getenv(temp_c_string(name));
    if !value return "";
    return copy_string(to_string(value));
}

#scope_file
kit_libc :: #system_library "libc";
kit_getenv :: (name: *u8) -> *u8 #foreign kit_libc "getenv";
