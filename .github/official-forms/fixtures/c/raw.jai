// In a folder `c` a plain enum counts too.
Kind :: enum { A; B; }   // expect: P14
Said :: enum #specified { A :: 0; }   // expect: P14
Flags :: enum_flags { A; }   // expect: P14
Noted :: enum @Note { A; B; }   // expect: P14
Typed_Noted :: enum s32 @Note { A; B; }
Typed :: enum s32 { A; B; }
Typed_Flags :: enum_flags u32 { A; B; }
