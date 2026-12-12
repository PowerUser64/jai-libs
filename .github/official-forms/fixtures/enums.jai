// enum_flags needs a type everywhere, an enum only in a folder `c`.
Flags :: enum_flags { A; B; }   // expect: P14
Said_Flags :: enum_flags #specified { A :: 1; B :: 2; }   // expect: P14
Held :: struct { flags: enum_flags { A; B; }; }   // expect: P14
Open_Below :: enum_flags   // expect: P14
{
    A;
}
Noted :: enum_flags @Note { A; }   // expect: P14
Noted_More :: enum_flags @Note(a=1,b) #specified @Other { A :: 1; }   // expect: P14
Typed_Noted :: enum_flags u32 @Note { A; }
Typed_Flags :: enum_flags u32 { A; B; }
Typed_Said :: enum_flags u16 #specified { A :: 1; }
Plain :: enum { A; B; }
// enum_flags { in a comment
TEXT :: "enum_flags { in a string }";
