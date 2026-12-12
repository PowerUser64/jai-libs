// Enums as the generators write them, imported under a name as the raw modules are: clap_transport_flags, git_status_opt_t.
transport_flags :: enum u32 {
    HAS_TEMPO :: cast(u32) (1);
    TRANSPORT_HAS_TEMPO :: HAS_TEMPO;
    HAS_BEATS :: cast(u32) (2);
    TRANSPORT_HAS_BEATS :: HAS_BEATS;
    HAS_SECONDS :: cast(u32) (4);
    TRANSPORT_HAS_SECONDS :: HAS_SECONDS;
    HAS_TIME_SIGNATURE :: cast(u32) (8);
    TRANSPORT_HAS_TIME_SIGNATURE :: HAS_TIME_SIGNATURE;
}
