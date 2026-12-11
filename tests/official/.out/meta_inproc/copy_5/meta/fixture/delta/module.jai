// Fixture library delta: a deliberate type error, so its example and tests fail to compile.
broken_value :: () -> int {
    value: int = "this is not a number";
    return value;
}
