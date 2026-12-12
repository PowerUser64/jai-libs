// Our JSON on its own, against expectations that came from elsewhere: the JSON and Unicode standards, and Python for floats.
#import "Basic";
#import "String";
#import "Math";
#import "Extensions/Testing";
#load "../powers.jai";

text_of :: (value: $T) -> string {
    copy := value;
    text, problem := Ours.json_text(*copy);
    return ifx problem then tprint("PROBLEM %", problem) else text;
}

// The problem with reading `text`, or "".
problem_of :: ($T: Type, text: string) -> string {
    out: T;
    return Ours.json_read(text, *out, "it");
}

value_of :: (t: *Test, $T: Type, text: string, loc := #caller_location) -> T {
    out: T;
    problem := Ours.json_read(text, *out, "it");
    expect(!problem, tprint("%: %", text, problem), loc = loc);
    return out;
}

// ---- Floats --------------------------------------------------------------------------------------------------------

the_table_of_powers_is_exact :: (t: *Test) {
    // A whole number in 64-bit words holding 32 bits each, the lowest first.
    Whole :: struct { words: [80] u64; }
    times :: (a: *Whole, factor: u64) {
        carry: u64;
        for * a.words {
            carry += it.* * factor;
            it.* = carry & 0xffff_ffff;
            carry >>= 32;
        }
        assert(!carry);
    }
    bit_count :: (a: *Whole) -> int {
        i := a.words.count - 1;
        while i && !a.words[i] i -= 1;
        bits := 0;
        while a.words[i] >> bits bits += 1;
        return i * 32 + bits;
    }
    bit :: (a: *Whole, i: int) -> u64 { return ifx i < 0 then 0 else (a.words[i / 32] >> (i % 32)) & 1; }

    expect_equal(POWERS.count, (324 - SMALLEST_POWER + 1) * 2);
    power: Whole;
    power.words[0] = 1;
    for exponent: 0..324 {
        // Its top 128 bits.
        bits := bit_count(*power);
        high, low: u64;
        for 0..63 high = high * 2 + bit(*power, bits - 1 - it);
        for 64..127 low = low * 2 + bit(*power, bits - 1 - it);
        i := (exponent - SMALLEST_POWER) * 2;
        expect(POWERS[i] == high && POWERS[i + 1] == low, tprint("10^%", exponent));
        times(*power, 10);
    }

    // Of a negative power, x is right if x - 1 < 2^n / 10^e <= x, where n makes x 128 bits long: (x - 1) * 10^e < 2^n <= x * 10^e.
    power = .{};
    power.words[0] = 1;
    for exponent: 1..-SMALLEST_POWER {
        times(*power, 10);
        i := (-exponent - SMALLEST_POWER) * 2;
        expect(POWERS[i] >> 63 == 1, tprint("10^-% isn't 128 bits", exponent));
        product: Whole;
        parts := u64.[POWERS[i + 1] & 0xffff_ffff, POWERS[i + 1] >> 32, POWERS[i] & 0xffff_ffff, POWERS[i] >> 32];
        for part, shift: parts {
            carry: u64;
            for 0..power.words.count - 5 {
                carry += power.words[it] * part + product.words[it + shift];
                product.words[it + shift] = carry & 0xffff_ffff;
                carry >>= 32;
            }
        }
        // x * 10^e is at least 2^n, and less than 10^e more: its bits under the top one are less than 10^e.
        top := bit_count(*product) - 1;
        product.words[top / 32] &= ~((cast(u64) 1) << (top % 32));
        less := false;
        j := power.words.count - 1;
        while j >= 0 {
            if product.words[j] != power.words[j] {
                less = product.words[j] < power.words[j];
                break;
            }
            j -= 1;
        }
        expect(less, tprint("10^-%", exponent));
    }
} @test

Float_Case :: struct { text: string; double: u64; single: u32; }

// The bits are Python's for float64, and for float32 they come from exact fractions in Python. The long ones are exactly halfway
// between two floats, and right beside that.
FLOAT_CASES :: Float_Case.[
    .{"0", 0x0000000000000000, 0x00000000},
    .{"1", 0x3ff0000000000000, 0x3f800000},
    .{"0.1", 0x3fb999999999999a, 0x3dcccccd},
    .{"0.3", 0x3fd3333333333333, 0x3e99999a},
    .{"9007199254740993", 0x4340000000000000, 0x5a000000},
    .{"9007199254740992.5", 0x4340000000000000, 0x5a000000},
    .{"9007199254740995", 0x4340000000000002, 0x5a000000},
    .{"9007199254740993.00000000000000000000000001", 0x4340000000000001, 0x5a000000},
    .{"1e23", 0x44b52d02c7e14af6, 0x65a96816},
    .{"8.5e22", 0x44b1ffdbf6b2b2eb, 0x658ffee0},
    .{"4.9406564584124654e-324", 0x0000000000000001, 0x00000000},
    .{"2.4703282292062327e-324", 0x0000000000000000, 0x00000000},
    .{"2.4703282292062328e-324", 0x0000000000000001, 0x00000000},
    .{"2.2250738585072011e-308", 0x000fffffffffffff, 0x00000000},
    .{"2.2250738585072014e-308", 0x0010000000000000, 0x00000000},
    .{"1.7976931348623157e308", 0x7fefffffffffffff, 0x7f800000},
    .{"1.7976931348623158e308", 0x7fefffffffffffff, 0x7f800000},
    .{"6.9294956446009195e15", 0x43389e56ee5e7a58, 0x59c4f2b7},
    .{"5e-324", 0x0000000000000001, 0x00000000},
    .{"3e-324", 0x0000000000000001, 0x00000000},
    .{"2e-324", 0x0000000000000000, 0x00000000},
    .{"1.401298464324817e-45", 0x36a0000000000000, 0x00000001},
    .{"7.006492321624085e-46", 0x3690000000000000, 0x00000000},
    .{"7.006492321624086e-46", 0x3690000000000000, 0x00000001},
    .{"1.17549435e-38", 0x380fffffff9fdba8, 0x00800000},
    .{"3.4028234664e38", 0x47efffffe000981d, 0x7f7fffff},
    .{"3.4028235677973366e38", 0x47effffff0000000, 0x7f7fffff},
    .{"3.4028235677973362e38", 0x47efffffefffffff, 0x7f7fffff},
    .{"16777217", 0x4170000010000000, 0x4b800000},
    .{"16777217.0000000001", 0x4170000010000000, 0x4b800001},
    .{"16777219", 0x4170000030000000, 0x4b800002},
    .{"447214279313814880267", 0x44383e584997d643, 0x61c1f2c2},
    .{"0.000000000000000000000000000000000000000000000000000000000000000000000000000001e78", 0x3ff0000000000000, 0x3f800000},
    .{"123456789012345678901234567890e-30", 0x3fbf9add3746f65f, 0x3dfcd6ea},
    .{"74109846876186981626485318930233205854758970392148714663837852375101326090531312779794975454245398856969484704316857659638998506553390969459816219401617281718945106978546710679176872575177347315553307795408549809608457500958111373034747658096871009590975442271004757307809711118935784838675653998783503015228055934046593739791790738723868299395818481660169122019456499931289798411362062484498678713572180352209017023903285791732520220528974020802906854021606612375549983402671300035812486479041385743401875520901590172592547146296175134159774938718574737870961645638908718119841271673056017045493004705269590165763776884908267986972573366521765567941072508764337560846003984904972149117463085539556354188641513168478436313080237596295773983001708984375e-1075", 0x0000000000000002, 0x00000000},
    .{"74109846876186981626485318930233205854758970392148714663837852375101326090531312779794975454245398856969484704316857659638998506553390969459816219401617281718945106978546710679176872575177347315553307795408549809608457500958111373034747658096871009590975442271004757307809711118935784838675653998783503015228055934046593739791790738723868299395818481660169122019456499931289798411362062484498678713572180352209017023903285791732520220528974020802906854021606612375549983402671300035812486479041385743401875520901590172592547146296175134159774938718574737870961645638908718119841271673056017045493004705269590165763776884908267986972573366521765567941072508764337560846003984904972149117463085539556354188641513168478436313080237596295773983001708984375.0000000001e-1075", 0x0000000000000002, 0x00000000},
    .{"74109846876186981626485318930233205854758970392148714663837852375101326090531312779794975454245398856969484704316857659638998506553390969459816219401617281718945106978546710679176872575177347315553307795408549809608457500958111373034747658096871009590975442271004757307809711118935784838675653998783503015228055934046593739791790738723868299395818481660169122019456499931289798411362062484498678713572180352209017023903285791732520220528974020802906854021606612375549983402671300035812486479041385743401875520901590172592547146296175134159774938718574737870961645638908718119841271673056017045493004705269590165763776884908267986972573366521765567941072508764337560846003984904972149117463085539556354188641513168478436313080237596295773983001708984374.9999999999e-1075", 0x0000000000000001, 0x00000000},
    .{"123516411460311636044142198217055343091264950653581191106396420625168876817552187966324959090408998094949141173861429432731664177588984949099693699002695469531575178297577851131961454291962245525922179659014249682680762501596852288391246096828118349318292403785007928846349518531559641397792756664639171692046759890077656232986317897873113832326364136100281870032427499885482997352270104140831131189286967253681695039838809652887533700881623368004844756702677687292583305671118833393020810798402309572336459201502650287654245243826958556932958231197624563118269409398181196866402119455093361742488341175449316942939628141513779978287622277536275946568454181273895934743339974841620248529105142565927256981069188614130727188467062660492956638336181640625e-1075", 0x0000000000000002, 0x00000000},
    .{"123516411460311636044142198217055343091264950653581191106396420625168876817552187966324959090408998094949141173861429432731664177588984949099693699002695469531575178297577851131961454291962245525922179659014249682680762501596852288391246096828118349318292403785007928846349518531559641397792756664639171692046759890077656232986317897873113832326364136100281870032427499885482997352270104140831131189286967253681695039838809652887533700881623368004844756702677687292583305671118833393020810798402309572336459201502650287654245243826958556932958231197624563118269409398181196866402119455093361742488341175449316942939628141513779978287622277536275946568454181273895934743339974841620248529105142565927256981069188614130727188467062660492956638336181640625.0000000001e-1075", 0x0000000000000003, 0x00000000},
    .{"123516411460311636044142198217055343091264950653581191106396420625168876817552187966324959090408998094949141173861429432731664177588984949099693699002695469531575178297577851131961454291962245525922179659014249682680762501596852288391246096828118349318292403785007928846349518531559641397792756664639171692046759890077656232986317897873113832326364136100281870032427499885482997352270104140831131189286967253681695039838809652887533700881623368004844756702677687292583305671118833393020810798402309572336459201502650287654245243826958556932958231197624563118269409398181196866402119455093361742488341175449316942939628141513779978287622277536275946568454181273895934743339974841620248529105142565927256981069188614130727188467062660492956638336181640624.9999999999e-1075", 0x0000000000000002, 0x00000000},
    .{"222507385850720113605740979670913197593481954635164564802342610972482222202107694551652952390813508791414915891303962110687008643869459464552765720740782062174337998814106326732925355228688137214901298112245145188984905722230728525513315575501591439747639798341180199932396254828901710708185069063066665599493827577257201576306269066333264756530000924588831643303777979186961204949739037782970490505108060994073026293712895895000358379996720725430436028407889577179615094551674824347103070260914462157228988025818254518032570701886087211312807951223342628836862232150377566662250398253433597456888442390026549819838548794829220689472168983109969836584681402285424333066033985088644580400103493397042756718644338377048603786162277173854562306587467901408672332763671875e-1075", 0x0010000000000000, 0x00000000},
    .{"222507385850720113605740979670913197593481954635164564802342610972482222202107694551652952390813508791414915891303962110687008643869459464552765720740782062174337998814106326732925355228688137214901298112245145188984905722230728525513315575501591439747639798341180199932396254828901710708185069063066665599493827577257201576306269066333264756530000924588831643303777979186961204949739037782970490505108060994073026293712895895000358379996720725430436028407889577179615094551674824347103070260914462157228988025818254518032570701886087211312807951223342628836862232150377566662250398253433597456888442390026549819838548794829220689472168983109969836584681402285424333066033985088644580400103493397042756718644338377048603786162277173854562306587467901408672332763671875.0000000001e-1075", 0x0010000000000000, 0x00000000},
    .{"222507385850720113605740979670913197593481954635164564802342610972482222202107694551652952390813508791414915891303962110687008643869459464552765720740782062174337998814106326732925355228688137214901298112245145188984905722230728525513315575501591439747639798341180199932396254828901710708185069063066665599493827577257201576306269066333264756530000924588831643303777979186961204949739037782970490505108060994073026293712895895000358379996720725430436028407889577179615094551674824347103070260914462157228988025818254518032570701886087211312807951223342628836862232150377566662250398253433597456888442390026549819838548794829220689472168983109969836584681402285424333066033985088644580400103493397042756718644338377048603786162277173854562306587467901408672332763671874.9999999999e-1075", 0x000fffffffffffff, 0x00000000},
    .{"222507385850720163012305563795567615250361241457301801308322872404958664760675944619203679411688695321398552054903200090343478188441232557218436756334761702051817599892294139362996674259828589999483014897143355557856769327930601597818316214242506796246078529588519927249357768832073249247992481686923224716596493432925878395010225097395757951057160073834364573849432419299709217920738991976169431413149717326525502008499797367678374315520581880443916381057236779117517775622749741380425338708447819365553307386742083452616251302946202273010905482006765402020154711200202813970014157525912344017736224427371246815175018974555997865323425588621961151633592416795802960447706494647018477736093430045142168360701364747951396213837722826145437693412532098591327667236328125e-1075", 0x0010000000000000, 0x00000000},
    .{"222507385850720163012305563795567615250361241457301801308322872404958664760675944619203679411688695321398552054903200090343478188441232557218436756334761702051817599892294139362996674259828589999483014897143355557856769327930601597818316214242506796246078529588519927249357768832073249247992481686923224716596493432925878395010225097395757951057160073834364573849432419299709217920738991976169431413149717326525502008499797367678374315520581880443916381057236779117517775622749741380425338708447819365553307386742083452616251302946202273010905482006765402020154711200202813970014157525912344017736224427371246815175018974555997865323425588621961151633592416795802960447706494647018477736093430045142168360701364747951396213837722826145437693412532098591327667236328125.0000000001e-1075", 0x0010000000000001, 0x00000000},
    .{"222507385850720163012305563795567615250361241457301801308322872404958664760675944619203679411688695321398552054903200090343478188441232557218436756334761702051817599892294139362996674259828589999483014897143355557856769327930601597818316214242506796246078529588519927249357768832073249247992481686923224716596493432925878395010225097395757951057160073834364573849432419299709217920738991976169431413149717326525502008499797367678374315520581880443916381057236779117517775622749741380425338708447819365553307386742083452616251302946202273010905482006765402020154711200202813970014157525912344017736224427371246815175018974555997865323425588621961151633592416795802960447706494647018477736093430045142168360701364747951396213837722826145437693412532098591327667236328124.9999999999e-1075", 0x0010000000000000, 0x00000000},
    .{"100000000000000011102230246251565404236316680908203125e-53", 0x3ff0000000000000, 0x3f800000},
    .{"100000000000000011102230246251565404236316680908203125.0000000001e-53", 0x3ff0000000000001, 0x3f800000},
    .{"100000000000000011102230246251565404236316680908203124.9999999999e-53", 0x3ff0000000000000, 0x3f800000},
    .{"100000000000000033306690738754696212708950042724609375e-53", 0x3ff0000000000002, 0x3f800000},
    .{"100000000000000033306690738754696212708950042724609375.0000000001e-53", 0x3ff0000000000002, 0x3f800000},
    .{"100000000000000033306690738754696212708950042724609374.9999999999e-53", 0x3ff0000000000001, 0x3f800000},
    .{"9007199254740993", 0x4340000000000000, 0x5a000000},
    .{"9007199254740993.0000000001", 0x4340000000000001, 0x5a000000},
    .{"9007199254740992.9999999999", 0x4340000000000000, 0x5a000000},
    .{"179769313486231560835325876058105298516207002341652166261661174625869553267292326574530099287946549246750631490335877017522087105926987962906277604735569213290190919152394180476217125334960946356387261286640198029037799514183602981511756283727771403830521483963923935633133642802139091669457927874464075218944", 0x7feffffffffffffe, 0x7f800000},
    .{"179769313486231560835325876058105298516207002341652166261661174625869553267292326574530099287946549246750631490335877017522087105926987962906277604735569213290190919152394180476217125334960946356387261286640198029037799514183602981511756283727771403830521483963923935633133642802139091669457927874464075218944.0000000001", 0x7fefffffffffffff, 0x7f800000},
    .{"179769313486231560835325876058105298516207002341652166261661174625869553267292326574530099287946549246750631490335877017522087105926987962906277604735569213290190919152394180476217125334960946356387261286640198029037799514183602981511756283727771403830521483963923935633133642802139091669457927874464075218943.9999999999", 0x7feffffffffffffe, 0x7f800000},
    .{"2101947696487225606385594374934874196920392912814773657635602425834686624028790902229957282543182373046875e-150", 0x36a8000000000000, 0x00000002},
    .{"11754942807573642917278829910357665133228589927589904276829631184250030649651730385585324256680905818939208984375e-150", 0x380fffffe0000000, 0x00800000},
    .{"1000000059604644775390625e-24", 0x3ff0000010000000, 0x3f800000},
    .{"1000000178813934326171875e-24", 0x3ff0000030000000, 0x3f800002},
];

floats_are_read_to_the_nearest :: (t: *Test) {
    for FLOAT_CASES {
        for sign: string.["", "-"] {
            text := tprint("%1%2", sign, it.text);
            double: float64;
            expect_equal(Ours.json_read(text, *double), "");
            wanted := it.double | (ifx sign then (cast(u64) 1) << 63 else 0);
            expect_equal((cast(*u64) *double).*, wanted, tprint("% as float64", text));
            single: float32;
            problem := Ours.json_read(text, *single);
            if it.single == 0x7f800000 {
                expect(contains(problem, "doesn't fit in a float32") || contains(problem, "doesn't fit in a float"), problem);
                continue;
            }
            expect_equal(problem, "");
            expect_equal((cast(*u32) *single).*, it.single | (ifx sign then cast(u32) 0x80000000 else 0), tprint("% as float32", text));
        }
    }
    for string.["1.7976931348623159e308", "1e309", "-1e400", "1e999999999999999999999999", "179769313486231580793728971405303415079934132710037826936173778980444968292764750946649017977587207096330286416692887910946555547851940402630657488671505820681908902000708383676273854845817711531764475730270069855571366959622842914819860834936475292719074168444365510704342711559699508093042880177904174497792"] {
        double: float64;
        expect(contains(Ours.json_read(it, *double), "doesn't fit in a"), it);
    }
    for string.["0e999999999999999999999999", "1e-999999999999999999999999", "0.0e5", "-0e5", "1e-340", "99e-342", "1e-324"] {
        double: float64 = 5;
        expect_equal(Ours.json_read(it, *double), "");
        expect_equal(double, 0.0);
    }
    // Halfway to the next float after the smallest normal one goes down to even, but not with a 1 anywhere behind it.
    ties := 0;
    for FLOAT_CASES {
        e := find_index_from_left(it.text, #char "e");
        if e < 700 || !begins_with(it.text, "22250738585072016") || find_index_from_left(it.text, #char ".") >= 0 continue;
        expect_equal(it.double, cast(u64) 0x0010_0000_0000_0000);
        ties += 1;
        for zeros: int.[0, 10, 40, 100, 5000] {
            b: String_Builder;
            b.allocator = temp;
            print_to_builder(*b, "%.", slice(it.text, 0, e));
            for 1..zeros append(*b, "0");
            print_to_builder(*b, "1%", slice(it.text, e, it.text.count - e));
            value := value_of(t, float64, builder_to_string(*b,, temp));
            expect_equal((cast(*u64) *value).*, cast(u64) 0x0010_0000_0000_0001);
        }
    }
    expect_equal(ties, 1);
    // Ties with a power of ten that isn't a whole number's, and for float32 the largest that can tie.
    { value := value_of(t, float64, "5629499534213120625e-4"); expect_equal((cast(*u64) *value).*, cast(u64) 0x4300000000000000); }
    { value := value_of(t, float64, "5629499534213121875e-4"); expect_equal((cast(*u64) *value).*, cast(u64) 0x4300000000000002); }
    { value := value_of(t, float64, "7716049313271604375e-4"); expect_equal((cast(*u64) *value).*, cast(u64) 0x4305ee2a2eb5a5c4); }
    { value := value_of(t, float32, "3e10"); expect_equal((cast(*u32) *value).*, cast(u32) 0x50df8476); }
    // Digits enough to outweigh an exponent.
    b: String_Builder;
    b.allocator = temp;
    append(*b, "0.");
    for 1..12_000_000 append(*b, "0");
    append(*b, "15e12000001");
    expect_equal(value_of(t, float64, builder_to_string(*b,, temp)), 1.5);
} @test

floats_are_written_as_before :: (t: *Test) {
    Case :: struct { value: float64; text: string; }
    for Case.[.{0, "0.0"}, .{1, "1.0"}, .{-1.5, "-1.5"}, .{0.1, "0.1"}, .{100000, "100000.0"}, .{123456789012345678, "123456789012345680.0"},
              .{100000000000000000000.0, "100000000000000000000.0"}, .{1.0e21, "1e21"}, .{1.5e300, "1.5e300"}, .{0.000012345, "0.000012345"},
              .{0.000001, "0.000001"}, .{1.0e-7, "1e-7"}, .{1.25e-7, "1.25e-7"}, .{1.7976931348623157e308, "1.7976931348623157e308"},
              .{9007199254740992, "9007199254740992.0"}, .{0.3, "0.3"}, .{2.0e-3, "0.002"}] {
        expect_equal(text_of(it.value), it.text);
    }
    bits: u64 = 1;
    expect_equal(text_of((cast(*float64) *bits).*), "5e-324");
    bits = 0x0010_0000_0000_0000;
    expect_equal(text_of((cast(*float64) *bits).*), "2.2250738585072014e-308");
    bits = 0x3d30_0000_0000_0000;    // 2^-44, whose neighbours aren't equally far.
    expect_equal(text_of((cast(*float64) *bits).*), "5.684341886080802e-14");
    bits = (cast(u64) 1) << 63;
    expect_equal(text_of((cast(*float64) *bits).*), "-0.0");
    single: u32 = 1;
    expect_equal(text_of((cast(*float32) *single).*), "1e-45");
    expect_equal(text_of(cast(float32) 0.1), "0.1");
    expect_equal(text_of(cast(float32) 16777216), "16777216.0");
    expect_equal(text_of(cast(float32) 3.4028234e38), "3.4028235e38");
} @test

every_float_comes_back_to_the_bit :: (t: *Test) {
    r := Random.{3};
    for 1..20_000 {
        mark := get_temporary_storage_mark();
        defer set_temporary_storage_mark(mark);
        double := random_float(*r);
        back := value_of(t, float64, text_of(double));
        if (cast(*u64) *back).* != (cast(*u64) *double).* fail(t, tprint("%", formatFloat(double, mode = .SCIENTIFIC, trailing_width = 17)));
        bits := cast(u32) (next(*r) >> 32);
        single := (cast(*float32) *bits).*;
        if bits & 0x7f800000 == 0x7f800000 continue;
        again := value_of(t, float32, text_of(single));
        if (cast(*u32) *again).* != bits fail(t, tprint("float32 0x%", formatInt(bits, base = 16)));
    }
} @test

// NaN has no form in JSON but null, and that's how it was written before. Infinity became null too, and was lost.
nan_is_null_and_infinity_is_refused :: (t: *Test) {
    Pair :: struct { a: float64; b: float32; }
    zero := 0.0;
    nan := zero / zero;
    expect_equal(text_of(Pair.{nan, cast(float32) nan}), "{\"a\":null,\"b\":null}");
    pair := value_of(t, Pair, "{\"a\":null,\"b\":null}");
    expect(!(pair.a == pair.a) && !(pair.b == pair.b), "null should be NaN");
    for float64.[1 / zero, -1 / zero] {
        holder := Pair.{b = cast(float32) it};
        _, problem := Ours.json_text(*holder, "it");
        expect_equal(problem, "it.b: infinity has no form in JSON");
        expect_equal(text_of(float64.[1, it]), "PROBLEM [1]: infinity has no form in JSON");
    }
    expect_equal(problem_of(int, "null"), "it: expected an integer, not null (at byte 0)");
} @test

// ---- Integers and enums --------------------------------------------------------------------------------------------

integers_keep_every_bit_and_know_their_range :: (t: *Test) {
    check :: (t: *Test, $I: Type, low: string, high: string, under: string, over: string) {
        for string.[low, high, "0"] {
            value := value_of(t, I, it);
            expect_equal(text_of(value), it);
        }
        expect_equal(problem_of(I, under), tprint("it: % doesn't fit in a % (at byte 0)", under, I));
        expect_equal(problem_of(I, over), tprint("it: % doesn't fit in a % (at byte 0)", over, I));
    }
    check(t, s8, "-128", "127", "-129", "128");
    check(t, s16, "-32768", "32767", "-32769", "32768");
    check(t, s32, "-2147483648", "2147483647", "-2147483649", "2147483648");
    check(t, s64, "-9223372036854775808", "9223372036854775807", "-9223372036854775809", "9223372036854775808");
    check(t, u8, "0", "255", "-1", "256");
    check(t, u16, "0", "65535", "-1", "65536");
    check(t, u32, "0", "4294967295", "-1", "4294967296");
    check(t, u64, "0", "18446744073709551615", "-1", "18446744073709551616");
    check(t, s64, "9007199254740993", "-9007199254740993", "-99999999999999999999999", "99999999999999999999999");
    expect_equal(value_of(t, u8, "-0"), 0);
    for string.["01", "-01", "00"] expect_equal(problem_of(int, it), "it: a number can't start with a 0 and another digit (at byte 0)");
    for string.["1.0", "1e2", "0.5", "-1E+3"] {
        expect_equal(problem_of(int, it), tprint("it: expected an integer, not the number % (at byte 0)", it));
    }
} @test

Mode :: enum u8 { LIGHT; DARK :: 5; DIM :: 5; }
Perm :: enum_flags u8 { READ; WRITE; }
Wide :: enum u64 { ONE :: 1; }
Cased :: struct {
    plain: Night;
    kebab: Night;      @json(rename_all=kebab-case)
    camel: [] Night;   @json(rename_all=camelCase,skip_serializing_if=empty)
    upper: [2] Night;  @json(rename_all=UPPERCASE,default)
    both: Night;       @json(rename_all=snake_case,as_number)
    flags: Perm;       @json(rename_all=lowercase)
    deep: Deep_Night;
}
Night :: enum u8 { LIGHT_MODE; DARK_MODE; Http2X; }
Deep_Night :: struct @json(transparent) { night: Night; @json(rename_all=kebab-case)
}

// On a member, rename_all is about the names of the enum in it. Rows from before have them.
enum_names_follow_the_members_rename_all :: (t: *Test) {
    TEXT :: "{\"plain\":\"DARK_MODE\",\"kebab\":\"dark-mode\",\"camel\":[\"http2X\",\"lightMode\"],\"upper\":[\"DARK_MODE\",\"HTTP2X\"],\"both\":1,\"flags\":3,\"deep\":\"http2-x\"}";
    value := value_of(t, Cased, TEXT);
    expect_equal(value.kebab, Night.DARK_MODE);
    expect_equal(value.camel[0], Night.Http2X);
    expect_equal(value.deep.night, Night.Http2X);
    expect_equal(text_of(value), TEXT);
    expect_equal(problem_of(Cased, "{\"kebab\":\"DARK_MODE\"}"), "it.kebab: Night has no value named \"DARK_MODE\" (at byte 9)");
    expect_equal(problem_of(Cased, "{\"plain\":\"dark-mode\"}"), "it.plain: Night has no value named \"dark-mode\" (at byte 9)");
    value.kebab = cast,no_check(Night) 77;    // Without a name, so its number.
    expect(contains(text_of(value), "\"kebab\":77,"));
} @test

Enums :: struct { mode: Mode; perm: Perm; wide: Wide; number: Mode; @json(as_number)
                  modes: [] Mode; @json(as_number)
}

enums_go_by_name_and_flags_by_number :: (t: *Test) {
    value := Enums.{.DARK, .READ | .WRITE, .ONE, .DARK, .[.LIGHT, .DIM]};
    text := text_of(value);
    expect_equal(text, "{\"mode\":\"DARK\",\"perm\":3,\"wide\":\"ONE\",\"number\":5,\"modes\":[0,5]}");
    back := value_of(t, Enums, text);
    expect(same(type_info(Enums), *value, *back));
    expect_equal(value_of(t, Mode, "\"DIM\""), Mode.DARK);
    expect_equal(value_of(t, Mode, "\"\\u0044ARK\""), Mode.DARK);
    expect_equal(problem_of(Mode, "\"dark\""), "it: Mode has no value named \"dark\" (at byte 0)");
    expect_equal(problem_of(Mode, "true"), "it: expected a name, not true (at byte 0)");
    expect_equal(problem_of(Perm, "\"READ\""), "it: expected an integer, not a string (at byte 0)");
    expect_equal(problem_of(Perm, "256"), "it: 256 doesn't fit in a Perm (at byte 0)");
    // A value without a name goes by its number, which has to come back too.
    expect_equal(text_of(cast,no_check(Mode) 9), "9");
    expect_equal(cast(int) value_of(t, Mode, "9"), 9);
    expect_equal(problem_of(Mode, "256"), "it: 256 doesn't fit in a Mode (at byte 0)");
    all := cast,no_check(Wide) -1;
    expect_equal(text_of(all), "-1");
    expect_equal(value_of(t, Wide, "-1"), all);
    expect_equal(problem_of(Mode, "-1"), "it: -1 doesn't fit in a Mode (at byte 0)");
} @test

bools_are_words :: (t: *Test) {
    expect_equal(text_of(bool.[true, false]), "[true,false]");
    both := value_of(t, [2] bool, " [ true , false ] ");
    expect(both[0] && !both[1], "true and false");
    other := value_of(t, [2] bool, "[false,true]");
    expect(!other[0] && other[1], "false and true");
    for string.["1", "\"true\"", "null"] expect(begins_with(problem_of(bool, it), "it: expected true or false, not "), it);
    expect_equal(problem_of(bool, "tru"), "it: expected `true` (at byte 0)");
} @test

// ---- Strings -------------------------------------------------------------------------------------------------------

strings_are_escaped_where_json_needs_it :: (t: *Test) {
    SHORT :: string.["\\b", "\\t", "\\n", "", "\\f", "\\r"];    // From 8.
    for c: 0..127 {
        one := tprint("%", "x");
        one[0] = xx c;
        wanted := one;
        if c < 0x20 wanted = tprint("\\u00%", formatInt(c, base = 16, minimum_digits = 2));
        if c >= 8 && c <= 13 && SHORT[c - 8] wanted = SHORT[c - 8];
        if c == #char "\"" || c == #char "\\" wanted = tprint("\\%", one);
        text := text_of(one);
        expect_equal(text, tprint("\"%\"", wanted));
        expect_equal(value_of(t, string, text), one);
        // Anywhere in a longer one, for the loop that takes eight at a time.
        for before: 0..17 {
            b: String_Builder;
            b.allocator = temp;
            for 1..before append(*b, "a");
            print_to_builder(*b, "%1zz%1%1", one);
            long := builder_to_string(*b,, temp);
            expect_equal(value_of(t, string, text_of(long)), long);
        }
        if c < 0x20 expect(contains(problem_of(string, tprint("\"ab%\"", one)), "has to be escaped (at byte 3)"), tprint("control character %", c));
    }
    expect_equal(text_of("é €/😀\x7f"), "\"é €/😀\x7f\"");
} @test

// Escapes make text up to six times as long. What is allocated next must start after it.
text_stays_within_its_memory :: (t: *Test) {
    for c: u8.[1, #char "\"", 0xff, #char "a"] for count: 0..600 {
        mark := get_temporary_storage_mark();
        defer set_temporary_storage_mark(mark);
        long := talloc_string(count);
        for 0..count - 1 long[it] = c;
        // On its own, since more text after it would make room, too late.
        text, problem := Ours.json_text(*long);
        after := cast(*u8) talloc(1);
        expect(!problem, problem);
        each := ifx c == 1 then 6 else ifx c == #char "\"" then 2 else ifx c == 0xff then 3 else 1;
        expect_equal(text.count, each * count + 2);
        if after >= text.data && text.data + text.count > after fail(t, tprint("% times 0x%: the text goes % bytes too far", count, formatInt(c, base = 16), text.data + text.count - after));
        back: string;
        expect_equal(Ours.json_read(text, *back), "");
        if c != 0xff expect(back == long, "read back as something else");
    }
} @test

// The fast loop writes eight bytes at a time, and numbers are put together in place. Nothing may be written past what was allocated: the memory
// after it keeps what it had.
nothing_is_written_past_the_texts_memory :: (t: *Test) {
    check :: (t: *Test, value: *$T, what: int) {
        mark := get_temporary_storage_mark();
        defer set_temporary_storage_mark(mark);
        block := talloc(16384);
        memset(block, 0xcc, 16384);
        set_temporary_storage_mark(mark);
        text, problem := Ours.json_text(value);
        after := cast(*u8) talloc(64);
        if after < text.data || after > text.data + 8192 return;    // On another page.
        for 0..63 if after[it] != 0xcc {
            fail(t, tprint("%: byte % after the memory of % bytes of % was written", what, it, text.count, T));
            return;
        }
    }
    long := copy_string("x");
    free(long);
    for count: 230..560 {
        text := NewArray(count, u8);
        defer array_free(text);
        for * text it.* = #char "x";
        as_string := cast(string) text;
        check(t, *as_string, count);
        text[0] = 1;
        check(t, *as_string, count);
        text[0] = #char "x";
        text[count / 2] = 1;
        check(t, *as_string, count);
    }
    for count: 1..200 {
        numbers := NewArray(count, s64);
        defer array_free(numbers);
        for * numbers it.* = -0x7fff_ffff_ffff_ffff;
        check(t, *numbers, count);
        for * numbers it.* = it_index * 7;
        check(t, *numbers, count);
    }
} @test

// UTF-8 worked out another way: what each sequence of up to four bytes should be comes from writing every character there is.
utf8_is_checked_both_ways :: (t: *Test) {
    for code: 0x80..0x10ffff {
        // All up to U+FFFF, then every 61st.
        if code > 0xffff && code % 61 continue;
        mark := get_temporary_storage_mark();
        defer set_temporary_storage_mark(mark);
        b: String_Builder;
        b.allocator = temp;
        append_character(*b, xx code);
        one := builder_to_string(*b,, temp);
        surrogate := code >= 0xd800 && code < 0xe000;
        text := text_of(one);
        if surrogate {
            expect_equal(text, "\"\xef\xbf\xbd\xef\xbf\xbd\xef\xbf\xbd\"");
            expect_equal(problem_of(string, tprint("\"%\"", one)), "it: the string isn't UTF-8 (at byte 1)");
            continue;
        }
        if text != tprint("\"%\"", one) || value_of(t, string, text) != one fail(t, tprint("U+%", formatInt(code, base = 16)));
        // Its escape, in small and in capital letters.
        escaped: string;
        if code > 0xffff escaped = tprint("\\u%1\\u%2", formatInt(0xd800 + ((code - 0x10000) >> 10), base = 16), formatInt(0xdc00 + ((code - 0x10000) & 0x3ff), base = 16));
        else escaped = tprint("\\u%", formatInt(code, base = 16, minimum_digits = 4));
        if value_of(t, string, tprint("\"%\"", escaped)) != one fail(t, escaped);
        if code > 0xffff continue;
        capitals := tprint("\"-\\u%-\"", to_upper_copy(slice(escaped, 2, 4),, temp));
        if value_of(t, string, capitals) != tprint("-%-", one) fail(t, capitals);
    }
    // Too long for its character, cut short, out of range, and bytes that start nothing. Each byte becomes one U+FFFD.
    for string.["\xc0\x80", "\xc1\xbf", "\xe0\x80\x80", "\xe0\x9f\xbf", "\xf0\x80\x80\x80", "\xf0\x8f\xbf\xbf", "\xf4\x90\x80\x80", "\xf5\x80\x80\x80", "\xff", "\x80",
                "\xc3", "\xe2\x82", "\xf0\x9f\x98", "\xe2", "\xf0"] {
        b: String_Builder;
        b.allocator = temp;
        for 1..it.count append(*b, "\xef\xbf\xbd");
        replaced := builder_to_string(*b,, temp);
        expect_equal(text_of(it), tprint("\"%\"", replaced));
        expect_equal(text_of(tprint("a%b", it)), tprint("\"a%b\"", replaced));
        expect_equal(problem_of(string, tprint("\"%\"", it)), "it: the string isn't UTF-8 (at byte 1)");
        expect_equal(problem_of(string, tprint("\"\\n%", it)), "it: the string isn't UTF-8 (at byte 3)");
    }
} @test

surrogates_come_in_pairs :: (t: *Test) {
    expect_equal(value_of(t, string, "\"\\ud83d\\uDE00\\u0000\\/\""), "😀\0/");
    expect_equal(value_of(t, string, "\"\\udbff\\udfff\\ud800\\udc00\""), "\U0010ffff\U00010000");
    for string.["\\ud83d", "\\ude00", "\\ud83dx", "\\ud83d\\n", "\\ud83d\\u0041", "\\ud83d\\ud83d", "\\ude00\\ud83d", "\\ude00\\ude00", "\\udfff", "\\ud800\\udbff", "\\ud83d\\u12", "\\ud83d\\ue000", "\\ud83d\\uffff"] {
        expect_equal(problem_of(string, tprint("\"%\"", it)), "it: half of a surrogate pair on its own (at byte 1)");
    }
    for string.["\\u12", "\\u", "\\u00g0", "\\u 123", "\\u+123"] {
        expect_equal(problem_of(string, tprint("\"%\"", it)), "it: \\u needs four hexadecimal digits (at byte 1)");
    }
    for string.["\\x", "\\'", "\\U0041", "\\0", "\\\n"] {
        expect_equal(problem_of(string, tprint("\"%\"", it)), "it: an unknown escape in a string (at byte 1)");
    }
} @test

// ---- Syntax --------------------------------------------------------------------------------------------------------

Point :: struct { x: int; y: string; }

only_json_is_read :: (t: *Test) {
    // Each is bad as a Point's unknown member, so nothing is let through where nobody looks, and as the whole text.
    for string.["", "01", "-", "+1", "1.", ".5", "1e", "1e+", "1.e5", "0x10", "1_000", "nul", "nulll", "True", "NaN", "Infinity", "-Infinity", "'a'", "a", "\"",
                "\"a", "\"\\", "\"\\\"", "\"\t\"", "[", "[1", "[1,", "[1,]", "[,1]", "[1 2]", "[1;2]", "]", "{", "{\"a\"", "{\"a\":", "{\"a\":1", "{\"a\":1,", "{\"a\":1,}",
                "{a:1}", "{'a':1}", "{1:1}", "{\"a\" 1}", "{\"a\"::1}", "{\"a\":1 \"b\":2}", "{,}", "}", "[}", "{]", "[1}", "/**/1", "1//", "\x0c1", "\xa01", "\xef\xbb\xbf1", "\0", "1\0"] {
        member := tprint("{\"x\":1,\"y\":\"\",\"z\":%}", it);
        problem := problem_of(Point, member);
        expect(problem.count > 0, tprint("read %", member));
        expect(problem_of(Point, it).count > 0, tprint("read %", it));
        expect(problem_of(Point, tprint("{\"x\":1,\"y\":\"\"}%", it)).count > 0 || !it, tprint("read % after a value", it));
    }
    for string.["0", "-0", "1.5", "-1.5E-7", "1e5", "\"\"", "\"\\u00e9\"", "[]", "[[],{}]", "{}", "{\"a\":{\"a\":[]},\"a\":2}", "null", "true", "false", " [ 1 , 2 ] ", "\t\r\n 1"] {
        point := value_of(t, Point, tprint(" { \"z\" : % ,\"y\":\"q\",\r\n\t\"x\":7 } ", it));
        expect_equal(point.x, 7);
        expect_equal(point.y, "q");
    }
} @test

Window :: struct { title: string; size: [2] u16; }
Prefs :: struct {
    font_size: int;
    theme: string;
    windows: [] Window;
    main: Window;
    odd: int; @json(rename="my\u0020key")
}

problems_name_their_place :: (t: *Test) {
    START :: "{\"font_size\":12,\"theme\":\"a:b,{\\\"\",\"windows\":[{\"title\":\"\",\"size\":[1,2]},";
    Case :: struct { text: string; problem: string; }
    for Case.[
        .{"", "prefs: expected an object, not the end of the text (at byte 0)"},
        .{"5", "prefs: expected an object, not a number (at byte 0)"},
        .{"{}", "prefs: \"font_size\" is missing (at byte 1)"},
        .{"{\"font_size\":\"12\"}", "prefs.font_size: expected an integer, not a string (at byte 13)"},
        .{"{\"font_size\": 12.5}", "prefs.font_size: expected an integer, not the number 12.5 (at byte 14)"},
        .{"{\"font_size\":12,\"theme\":null}", "prefs.theme: expected a string, not null (at byte 24)"},
        .{"{\"font_size\":12,\"font_size\":12}", "prefs: \"font_size\" is there twice (at byte 16)"},
        .{"{\"my key\":[]}", "prefs.\"my key\": expected an integer, not an array (at byte 10)"},
        .{"{\"main\":{\"size\":[1,2,3]}}", "prefs.main.size: the array has more than 2 items (at byte 16)"},
        .{"{\"main\":{\"size\":[1]}}", "prefs.main.size: the array has 1 items, not 2 (at byte 16)"},
        .{"{\"main\":{\"size\":[1,-2]}}", "prefs.main.size[1]: -2 doesn't fit in a u16 (at byte 19)"},
        .{"{\"main\":{\"size\":[1,2]}}", "prefs.main: \"title\" is missing (at byte 21)"},
        .{"{\"nobody\":{\"b\":[0,{\"c\":tru}]}}", "prefs.nobody.b[1].c: expected `true` (at byte 23)"},
        .{"{\"font_size\":12 x}", "prefs: expected `,` or `}`, not `x` (at byte 16)"},
        .{"{\"font_size\":12,\"theme\":\"abc", "prefs.theme: the string isn't closed (at byte 24)"},
        .{#run tprint("%1{\"title\":\"\",\"size\":[1,true]}]}", START), "prefs.windows[1].size[1]: expected an integer, not true (at byte 93)"},
        .{#run tprint("%1%2]}", START, 5), "prefs.windows[1]: expected an object, not a number (at byte 71)"},
        .{#run tprint("%1]}", START), "prefs.windows[1]: expected a value after the comma (at byte 71)"},
    ] {
        out: Prefs;
        expect_equal(Ours.json_read(it.text, *out, "prefs"), it.problem);
    }
    out: Prefs;
    expect_equal(Ours.json_read("{\"main\":5}", *out), "main: expected an object, not a number (at byte 8)");
    expect_equal(Ours.json_read("[]", *out), "the value: expected an object, not an array (at byte 0)");
    point: Point;
    expect_equal(Ours.json_read("{\"x\":1,\"y\":\"\"} {}", *point, "it"), "it: expected nothing more, not an object (at byte 15)");
    // A long key is cut, between characters.
    b: String_Builder;
    b.allocator = temp;
    append(*b, "{\"");
    for 1..1000 append(*b, "é ");
    append(*b, "\":x}");
    problem := Ours.json_read(builder_to_string(*b,, temp), *out, "prefs");
    expect(problem.count < 150 && contains(problem, "é ..."), problem);
} @test

// ---- Depth ---------------------------------------------------------------------------------------------------------

Node :: struct { kids: [] Node; }

nesting_has_a_limit :: (t: *Test) {
    nested :: (depth: int, open: string, close: string) -> string {
        b: String_Builder;
        b.allocator = temp;
        for 1..depth append(*b, open);
        for 1..depth append(*b, close);
        return builder_to_string(*b,, temp);
    }
    Empty :: struct {}
    // One for the object around it.
    expect_equal(problem_of(Empty, tprint("{\"a\":%}", nested(255, "[", "]"))), "");
    for string.["[", "{\"a\":"] {
        for depth: int.[256, 257, 100_000] {
            problem := problem_of(Empty, tprint("{\"a\":%}", nested(depth, it, "")));
            expect(contains(problem, "nested deeper than 256 levels"), problem);
        }
    }
    // Two for each node.
    deep: [130] Node;
    for 0..deep.count - 2 deep[it].kids = .{1, *deep[it + 1]};
    text, problem := Ours.json_text(*deep[2]);
    expect_equal(problem, "");
    expect_equal(problem_of(Node, text), "");
    text, problem = Ours.json_text(*deep[1]);
    expect(contains(problem, "nested deeper than 256 levels, so it couldn't be read back"), problem);
    expect_equal(text, "");
    // One more array around 256 levels is one too many.
    one_more: [1] Node;
    one_more[0] = deep[2];
    text, problem = Ours.json_text(*one_more);
    expect(contains(problem, "nested deeper than 256 levels, so it couldn't be read back"), problem);
    // Many side by side aren't deep.
    wide: [1000] Node;
    text, problem = Ours.json_text(*wide);
    expect_equal(problem, "");
    expect_equal(problem_of([1000] Node, text), "");
    expect_equal(problem_of(Empty, tprint("{\"a\":%}", text)), "");
    // The same for JSON of any shape, and for a table around it.
    any: Orm_Json;
    for level: 1..257 {
        around: Orm_Json;
        around.kind = ifx level & 1 then Ours.Orm_Json_Kind.ARRAY else .OBJECT;
        around.items.allocator = temp;
        array_add(*around.items, any);
        any = around;
        if level > 1 && level < 255 continue;
        text, problem = Ours.json_text(*any);
        expect_equal(problem.count > 0, level == 257, problem);
        if !problem {
            _, unread := Ours.parse_json(text,, temp);
            expect_equal(unread, "");
        }
        table: Table(string, Orm_Json);
        table.allocator = temp;
        table_set(*table, "a", any);
        text, problem = Ours.json_text(*table);
        expect_equal(contains(problem, "nested deeper than 256 levels, so it couldn't be read back"), level >= 256, problem);
    }
    for string.["[", "{\"a\":"] {
        close := ifx it == "[" then "]" else "}";
        inside := tprint("{\"a\":%}", nested(254, it, close));
        if it != "[" inside = replace(inside, "\"a\":}", "\"a\":1}",, temp);
        _, unread := Ours.parse_json(inside,, temp);
        expect_equal(unread, "");
        table: Table(string, Orm_Json);
        expect_equal(Ours.json_read(inside, *table), "");
        for depth: int.[256, 100_000] {
            _, unread := Ours.parse_json(tprint("{\"a\":%}", nested(depth, it, "")),, temp);
            expect(contains(unread, "nested deeper than 256 levels"), unread);
            expect(contains(Ours.json_read(tprint("{\"a\":%}", nested(depth, it, "")), *table), "nested deeper than 256 levels"));
        }
    }
    // One that holds itself.
    any.items[0] = any;
    text, problem = Ours.json_text(*any);
    expect(contains(problem, "nested deeper than 256 levels"));
    many: Orm_Json;
    many.kind = .ARRAY;
    many.items.allocator = temp;
    for 1..1000 array_add(*many.items, .{kind = ifx it & 1 then .ARRAY else .OBJECT});
    text, problem = Ours.json_text(*many);
    expect_equal(problem, "");
    tables: [1000] Table(string, int);
    text, problem = Ours.json_text(*tables);
    expect_equal(problem, "");
    // A value that holds itself, twice over, ends too.
    loop: [2] Node;
    loop[0].kids = loop;
    loop[1].kids = loop;
    text, problem = Ours.json_text(*loop[0]);
    expect(contains(problem, "nested deeper than 256 levels"), problem);
} @test

// ---- Notes ---------------------------------------------------------------------------------------------------------

#insert -> string {
    b: String_Builder;
    for string.["camelCase", "snake_case", "kebab-case", "PascalCase", "SCREAMING_SNAKE_CASE", "SCREAMING-KEBAB-CASE", "lowercase", "UPPERCASE"] {
        print_to_builder(*b, "Rule_% :: struct @json(rename_all=%) { font_size: int; XMLHttp: int; _lead: int; a__b_: int; x1Y2: int; ABCd: int; keep_me: int; @json(rename=K)\n }\n", it_index, it);
    }
    return builder_to_string(*b);
};

rename_all_has_eight_rules :: (t: *Test) {
    check :: (t: *Test, value: $T, keys: ..string) {
        b: String_Builder;
        b.allocator = temp;
        for keys print_to_builder(*b, "%1\"%2\":0", ifx it_index then "," else "{", it);
        append(*b, ",\"K\":0}");
        expect_equal(text_of(value), builder_to_string(*b,, temp));
    }
    check(t, Rule_0.{}, "fontSize", "xmlHttp", "lead", "aB", "x1Y2", "abCd");
    check(t, Rule_1.{}, "font_size", "xml_http", "lead", "a_b", "x1_y2", "ab_cd");
    check(t, Rule_2.{}, "font-size", "xml-http", "lead", "a-b", "x1-y2", "ab-cd");
    check(t, Rule_3.{}, "FontSize", "XmlHttp", "Lead", "AB", "X1Y2", "AbCd");
    check(t, Rule_4.{}, "FONT_SIZE", "XML_HTTP", "LEAD", "A_B", "X1_Y2", "AB_CD");
    check(t, Rule_5.{}, "FONT-SIZE", "XML-HTTP", "LEAD", "A-B", "X1-Y2", "AB-CD");
    check(t, Rule_6.{}, "font_size", "xmlhttp", "_lead", "a__b_", "x1y2", "abcd");
    check(t, Rule_7.{}, "FONT_SIZE", "XMLHTTP", "_LEAD", "A__B_", "X1Y2", "ABCD");
} @test

Noted :: struct {
    id: int = 3;        @json(alias=number,alias=nr)
    secret: string = "s"; @json(skip)
    size: int = 12;     @json(default,rename="text\u0020size")
    tags: [] string;    @json(skip_serializing_if=empty)
    zoom: float64;      @json(skip_serializing_if=zero)
    out: int = 1;       @json(skip_deserializing)
    in: int = 2;        @json(skip_serializing,default)
}

notes_are_followed :: (t: *Test) {
    value := Noted.{secret = "hidden", tags = string.["a"], zoom = 1.5, out = 5, in = 6};
    expect_equal(text_of(value), "{\"id\":3,\"text size\":12,\"tags\":[\"a\"],\"zoom\":1.5,\"out\":5}");
    expect_equal(text_of(Noted.{}), "{\"id\":3,\"text size\":12,\"out\":1}");
    a := value_of(t, Noted, "{\"nr\":8,\"secret\":5,\"in\":9,\"out\":7}");
    expect_equal(a.id, 8);
    expect_equal(a.secret, "s");    // Skipped, and so left alone.
    expect_equal(a.size, 12);
    expect_equal(a.tags.count, 0);
    expect_equal(a.out, 1);
    expect_equal(a.in, 9);
    expect_equal(problem_of(Noted, "{\"nr\":8,\"id\":1}"), "it: \"id\" is there twice (at byte 8)");
    expect_equal(problem_of(Noted, "{\"size\":8}"), "it: \"id\" is missing (at byte 9)");
    minus_zero: float64 = 0;
    minus_zero = -minus_zero;
    expect_equal(text_of(minus_zero), "-0.0");
    expect_equal(text_of(Noted.{zoom = minus_zero}), text_of(Noted.{}));    // It equals zero, so it's left out, as it always was.
    // What was left out for being empty is empty again, whatever was there.
    b := Noted.{tags = string.["old"], zoom = 9};
    expect_equal(Ours.json_read("{\"id\":1}", *b), "");
    expect_equal(b.tags.count, 0);
    expect_equal(b.zoom, 0.0);
} @test

Size :: struct @json(rename_all=UPPERCASE) { width: int; height: int; }
User_Id :: struct @json(transparent) { value: s64; }
Box :: struct @json(deny_unknown_fields) {
    owner: User_Id;
    size: Size; @json(flatten)
    others: [] User_Id;
}
Tolerant :: struct @json(default) { a: int = 5; b: string = "b"; size: Size; @json(flatten)
}

flatten_transparent_and_the_rest :: (t: *Test) {
    box := Box.{.{7}, .{1, 2}, .[.{8}]};
    text := text_of(box);
    expect_equal(text, "{\"owner\":7,\"WIDTH\":1,\"HEIGHT\":2,\"others\":[8]}");
    back := value_of(t, Box, text);
    expect(same(type_info(Box), *box, *back));
    expect_equal(problem_of(Box, "{\"owner\":7,\"size\":1}"), "it: Box has no \"size\" (at byte 11)");
    expect_equal(problem_of(Box, "{\"owner\":7,\"WIDTH\":1,\"others\":[]}"), "it: \"HEIGHT\" is missing (at byte 32)");
    tolerant := value_of(t, Tolerant, "{\"HEIGHT\":4}");
    expect_equal(tolerant.a, 5);
    expect_equal(tolerant.b, "b");
    expect_equal(tolerant.size.height, 4);
    // Items have their defaults too, whatever was in that memory.
    dirty := talloc(4096);
    memset(dirty, 0xaa, 4096);
    reset_temporary_storage();
    several := value_of(t, [..] Tolerant, "[{\"HEIGHT\":4},{\"a\":6},{}]");
    expect_equal(several.count, 3);
    for several {
        expect_equal(it.a, ifx it_index == 1 then 6 else 5);
        expect_equal(it.b, "b");
        expect_equal(it.size.width, 0);
    }
    // The array grows in temporary storage, where it is.
    expect(several.allocator.proc == temp.proc, "the array belongs to another allocator");
    array_add(*several, .{a = 9});
    expect_equal(several[3].a, 9);
    Seconds :: #type,distinct s64;
    Times :: struct { at: Seconds; all: [] Seconds; }
    times := Times.{xx 5, .[xx 6]};
    expect_equal(text_of(times), "{\"at\":5,\"all\":[6]}");
    expect_equal(cast(s64) value_of(t, Times, "{\"at\":5,\"all\":[6]}").all[0], 6);
    // Overlaid members each go out, as they always did.
    expect_equal(text_of(Vector2.{1, 2}), "{\"x\":1.0,\"y\":2.0,\"component\":[1.0,2.0]}");
} @test

// More than 64 members, so that which have been seen takes more than a word.
#insert -> string {
    b: String_Builder;
    append(*b, "Many :: struct {\n");
    for 0..129 print_to_builder(*b, "m%1: int; %2\n", it, ifx it % 10 == 3 then "@json(default)" else "");
    append(*b, "}\n");
    return builder_to_string(*b);
};

every_member_of_a_large_struct_counts :: (t: *Test) {
    value: Many;
    numbers := cast(*int) *value;
    for 0..129 numbers[it] = it * 7;
    back := value_of(t, Many, text_of(value));
    expect(memcmp(*back, *value, size_of(Many)) == 0);
    for left_out: 0..129 {
        // From the last to the first, too.
        b: String_Builder;
        b.allocator = temp;
        separator := "{";
        for 0..129 if 129 - it != left_out {
            print_to_builder(*b, "%1\"m%2\":1", separator, 129 - it);
            separator = ",";
        }
        append(*b, "}");
        problem := problem_of(Many, builder_to_string(*b,, temp));
        if left_out % 10 == 3 expect_equal(problem, "");
        else expect(contains(problem, tprint("it: \"m%\" is missing", left_out)), problem);
    }
    for 0..129 expect(contains(problem_of(Many, tprint("{\"m%1\":1,\"m%1\":1}", it)), "is there twice"));
} @test

// ---- Any JSON ------------------------------------------------------------------------------------------------------

any_json_is_kept_as_it_was_written :: (t: *Test) {
    // Numbers keep every digit and their spelling, objects the order of their members and those with the same name.
    for string.["null", "true", "false", "0", "-0", "-0.0", "1.50", "1e2", "1E+02", "0.1000", "9007199254740993", "123456789012345678901234567890",
                "1e400", "-1.5E-400", "\"\"", "\"a\\n\"", "[]", "{}", "[1,[2,{\"x\":null}],true]", "{\"b\":1,\"a\":2}", "{\"a\":1,\"a\":[2]}", "{\"\":{\"\":1}}"] {
        value := value_of(t, Orm_Json, it);
        expect_equal(Ours.json_to_string(value), it);
        expect_equal(text_of(value), it);
    }
    expect_equal(Ours.json_to_string(value_of(t, Orm_Json, " { \"\\u0061\" : [ 1 , \"\\u00e9\\/\" ] } ")), "{\"a\":[1,\"é/\"]}");
    expect_equal(Ours.json_to_string(.{}), "null");
    for string.["", "nul", "[1,]", "{\"a\"}", "01", "1.", "-", "\"\\ud83d\"", "[1] 2", "\"\xff\"", "{\"a\":1,}"] expect(problem_of(Orm_Json, it).count > 0, it);
    expect_equal(problem_of(Orm_Json, "{\"a\":[1,tru]}"), "it.a[1]: expected `true` (at byte 8)");

    b: String_Builder;
    b.allocator = temp;
    for 1..256 append(*b, "[");
    for 1..256 append(*b, "]");
    deep := builder_to_string(*b,, temp);
    expect_equal(Ours.json_to_string(value_of(t, Orm_Json, deep)), deep);
    expect(contains(problem_of(Orm_Json, tprint("[%]", deep)), "nested deeper than 256 levels"));
} @test

any_json_is_looked_into_by_paths :: (t: *Test) {
    value := value_of(t, Orm_Json, "{\"user\":{\"name\":\"Ada\",\"my key\":[10,{\"x\":1.5}],\"\":7},\"a\":1,\"a\":2,\"é.[\":3}");
    at :: (value: *Orm_Json, path: string) -> string {
        found := Ours.json_find(value, path);
        return ifx found then Ours.json_to_string(found.*) else "nothing";
    }
    expect_equal(at(*value, "user.name"), "\"Ada\"");
    expect_equal(at(*value, "user.\"my key\"[0]"), "10");
    expect_equal(at(*value, "user.\"my key\"[1].x"), "1.5");
    expect_equal(at(*value, "user.\"\""), "7");
    expect_equal(at(*value, "\"\\u00e9.[\""), "3");
    expect_equal(at(*value, "a"), "1");    // The first, as SQLite's ->> has it.
    expect(Ours.json_find(*value, "") == *value);
    quotes := value_of(t, Orm_Json, "{\"a\\\"b\":{\"\\\\\":[1,2]},\"a\":5}");
    expect_equal(at(*quotes, "\"a\\\"b\".\"\\\\\"[1]"), "2");
    expect_equal(at(*quotes, "\"a\\\"b"), "nothing");
    expect_equal(at(*quotes, "\"a\"b"), "nothing");
    for string.["b", "user.name.x", "user[0]", "user.\"my key\"[2]", "user.\"my key\"[-1]", "user.\"my key\"[", "user.\"my key\"[0", "user.\"my key\"[0]x", "user.", ".user", "user..name",
                "user.\"my key", "[0]", "[99999999999999999999]", "user.\"my key\"[99999999999999999999]", "user.\"my key\"[18446744073709551616]", "user.\"my key\"[]",
                "user[0]yz", "user.\"my key\"[0]yz", "user.\"my key\"[0]\"x\"", "user.\"my key\"yz", "user\"name\"", "user.\"my key\".\"\"", "user.\"my key", "user.\"a\\"] {
        expect_equal(at(*value, it), "nothing", it);
    }
} @test

any_json_to_and_from_types :: (t: *Test) {
    made, problem := Ours.make_json(Prefs.{font_size = 3, theme = "x", odd = 9});
    defer free_row(*made);
    expect_equal(problem, "");
    expect_equal(made.kind, Ours.Orm_Json_Kind.OBJECT);
    expect_equal(Ours.json_find(*made, "font_size").text, "3");

    prefs, back := Ours.json_as(made, Prefs);
    defer free_row(*prefs);
    expect_equal(back, "");
    expect_equal(prefs.theme, "x");
    expect_equal(prefs.odd, 9);
    number, wrong := Ours.json_as(made, int);
    expect_equal(wrong, "the value: expected an integer, not an object (at byte 0)");
    huge := value_of(t, Orm_Json, "9007199254740993");
    as_int, fine := Ours.json_as(huge, int);
    expect(!fine && as_int == 9007199254740993);
    as_small, too_big := Ours.json_as(huge, s32);
    expect_equal(too_big, "the value: 9007199254740993 doesn't fit in a s32 (at byte 0)");

    words, no_words := Ours.make_json(string.["a", "b"]);
    expect_equal(Ours.json_to_string(words), "[\"a\",\"b\"]");
    free_row(*words);
    zero := 0.0;
    none, infinite := Ours.make_json(1 / zero);
    expect(contains(infinite, "infinity has no form in JSON") && none.kind == .NULL);
    parsed, bad := Ours.parse_json("[1,");
    expect(bad.count > 0 && parsed.kind == .NULL && !parsed.items.count);

    // One put together by hand, and only then by someone who got it wrong.
    for string.["", "abc", "01", "1 ", " 1", "1,2", "0x1", "1.", ".5", "1e", "--1", "\"1\"", "+1", "NaN"] {
        hand := Orm_Json.{kind = .NUMBER, text = it};
        _, refused := Ours.json_text(*hand, "it");
        expect_equal(refused, tprint("it: `%` isn't a number", it));
        expect_equal(Ours.json_to_string(hand), "");
    }
} @test

// The test runner fails this on a leak or a wrong free, so it also proves what is freed.
any_json_can_be_changed :: (t: *Test) {
    value: Orm_Json;
    put :: (t: *Test, value: *Orm_Json, path: string, new: $T, wanted: string, loc := #caller_location) {
        before := Ours.json_to_string(value.*);
        problem := Ours.json_put(value, path, new);
        expect_equal(ifx problem then problem else Ours.json_to_string(value.*), wanted, loc = loc);
        if problem expect_equal(Ours.json_to_string(value.*), before, loc = loc);    // Nothing half done.
    }
    put(t, *value, "theme", "dark", "{\"theme\":\"dark\"}");
    put(t, *value, "theme", "light", "{\"theme\":\"light\"}");
    put(t, *value, "a.b.\"c d\"", 1.5, "{\"theme\":\"light\",\"a\":{\"b\":{\"c d\":1.5}}}");
    put(t, *value, "a.b", int.[1, 2], "{\"theme\":\"light\",\"a\":{\"b\":[1,2]}}");
    put(t, *value, "a.b[2]", true, "{\"theme\":\"light\",\"a\":{\"b\":[1,2,true]}}");
    put(t, *value, "a.b[0]", Point.{7, "y"}, "{\"theme\":\"light\",\"a\":{\"b\":[{\"x\":7,\"y\":\"y\"},2,true]}}");
    put(t, *value, "a.b[0].x", "seven", "{\"theme\":\"light\",\"a\":{\"b\":[{\"x\":\"seven\",\"y\":\"y\"},2,true]}}");
    put(t, *value, "a.b[4]", 1, "json_put: the array at `a.b` has only 3 items");
    put(t, *value, "a.b.c", 1, "json_put: `a.b` isn't an object");
    put(t, *value, "theme.x", 1, "json_put: `theme` isn't an object");
    put(t, *value, "new[0]", 1, "json_put: there is no array at `new`");
    put(t, *value, "new.er[0].x", 1, "json_put: there is no array at `new.er`");
    put(t, *value, "a[0]", 1, "json_put: there is no array at `a`");
    put(t, *value, "a..b", 1, "json_put: `a..b` isn't a path");
    put(t, *value, "", 1, "json_put: the path is empty. Assign the value itself");
    zero := 0.0;
    expect(contains(Ours.json_put(*value, "theme", 1 / zero), "infinity"));

    // Part of itself, which is copied before anything is freed.
    put(t, *value, "a", Ours.json_find(*value, "a.b[0]").*, "{\"theme\":\"light\",\"a\":{\"x\":\"seven\",\"y\":\"y\"}}");

    expect(Ours.json_drop(*value, "a.x"));
    expect_equal(Ours.json_to_string(value), "{\"theme\":\"light\",\"a\":{\"y\":\"y\"}}");
    for string.["a.x", "b", "", "a.y.z", "a[0]", "a."] expect(!Ours.json_drop(*value, it), it);
    expect(Ours.json_drop(*value, "theme"));
    expect(Ours.json_drop(*value, "a"));
    expect_equal(Ours.json_to_string(value), "{}");
    free_row(*value);

    // Every member of the name goes, and an array closes up.
    twice, _ := Ours.parse_json("{\"a\":\"1\",\"b\":[\"x\",\"y\",\"z\"],\"a\":\"2\"}");
    expect(Ours.json_drop(*twice, "a"));
    expect(Ours.json_drop(*twice, "b[1]"));
    expect_equal(Ours.json_to_string(twice), "{\"b\":[\"x\",\"z\"]}");
    copy := copy_row(twice);
    free_row(*twice);
    free_row(*twice);
    expect_equal(copy.items[0].items[1].text, "z");
    free_row(*copy);

    // What is borrowed is changed in temporary storage, and freeing nothing of it is right.
    borrowed := value_of(t, Orm_Json, "{\"a\":\"x\",\"b\":[]}");
    expect_equal(Ours.json_put(*borrowed, "a", "a longer text"), "");
    expect_equal(Ours.json_put(*borrowed, "b[0]", "y"), "");
    expect_equal(Ours.json_put(*borrowed, "c.d", "y"), "");
    expect(Ours.json_drop(*borrowed, "b[0]"));
    expect_equal(Ours.json_to_string(borrowed), "{\"a\":\"a longer text\",\"b\":[],\"c\":{\"d\":\"y\"}}");

    // The value's own allocator counts, not the one around the call.
    owned, _ := Ours.parse_json("{\"a\":[\"x\"]}");
    {
        push_allocator(temp);
        expect_equal(Ours.json_put(*owned, "a[1]", "y"), "");
        expect_equal(Ours.json_put(*owned, "b", "z"), "");
        expect(Ours.json_drop(*owned, "a[0]"));
    }
    reset_temporary_storage();
    for 1..64 talloc(4096);
    expect_equal(Ours.json_to_string(owned), "{\"a\":[\"y\"],\"b\":\"z\"}");
    free_row(*owned);
} @test

Open_Ended :: struct {
    id: int;
    extra: Orm_Json; @json(skip_serializing_if=null)
    more: [] Orm_Json;
}

any_json_as_a_member :: (t: *Test) {
    value := value_of(t, Open_Ended, "{\"id\":1,\"more\":[null,{\"a\":[1.10]}]}");
    expect_equal(value.extra.kind, Ours.Orm_Json_Kind.NULL);
    expect_equal(text_of(value), "{\"id\":1,\"more\":[null,{\"a\":[1.10]}]}");
    value.extra = value_of(t, Orm_Json, "false");
    expect_equal(text_of(value), "{\"id\":1,\"extra\":false,\"more\":[null,{\"a\":[1.10]}]}");
    expect_equal(Ours.json_read("{\"id\":1,\"more\":[]}", *value), "");
    expect_equal(value.extra.kind, Ours.Orm_Json_Kind.NULL);    // Left out, so null, whatever was there.
} @test

// ---- Tables --------------------------------------------------------------------------------------------------------

Tables :: struct {
    numbers: Table(string, int);
    sizes: Table(string, Size);    @json(skip_serializing_if=empty)
    nested: Table(string, Table(string, [] string));
    modes: Table(string, Mode);    @json(as_number,default)
    any: Table(string, Orm_Json);
}

tables_are_objects_in_the_order_of_their_keys :: (t: *Test) {
    push_allocator(temp);
    a, b: Table(string, int);
    names := string.["zeta", "alpha", "Beta", "", "é", "a b", "x10", "x9", "x", "\"q\"", "alphabet", "\n"];
    for names table_set(*a, it, it_index);
    for i: 0..500 table_set(*b, tprint("gone%", i), i);    // A larger table, with another order inside.
    for i: 0..500 table_remove(*b, tprint("gone%", i));
    i := names.count;
    while i {
        i -= 1;
        table_set(*b, names[i], i);
    }
    wanted := "{\"\":3,\"\\n\":11,\"\\\"q\\\"\":9,\"Beta\":2,\"a b\":5,\"alpha\":1,\"alphabet\":10,\"x\":8,\"x10\":6,\"x9\":7,\"zeta\":0,\"é\":4}";
    expect_equal(text_of(a), wanted);
    expect_equal(text_of(b), wanted);
    back := value_of(t, Table(string, int), wanted);
    expect(same_tables(*a, *back));
    empty: Table(string, int);
    expect_equal(text_of(empty), "{}");
    expect_equal(value_of(t, Table(string, int), "{}").count, 0);
    // `table_add` can put a key in twice, and it goes out once.
    table_add(*a, "zeta", 100);
    expect_equal(text_of(a).count, text_of(b).count + ifx table_find_pointer(*a, "zeta").* == 100 then 2 else 0);
    // Of members with the same name the last counts.
    last := value_of(t, Table(string, int), "{\"a\":1,\"b\":5,\"\\u0061\":2}");
    expect_equal(last.count, 2);
    expect_equal(table_find_pointer(*last, "a").*, 2);

    large: Table(string, int);
    for 0..20_000 table_set(*large, tprint("%", (it * 7919) % 20_011), it);
    text := text_of(large);
    again := value_of(t, Table(string, int), text);
    expect(same_tables(*large, *again));
    expect_equal(text_of(again), text);
} @test

tables_of_every_kind_of_value :: (t: *Test) {
    TEXT :: "{\"numbers\":{\"a\":-1},\"sizes\":{\"s\":{\"WIDTH\":1,\"HEIGHT\":2}},\"nested\":{\"\":{},\"x\":{\"y\":[\"1\",\"2\"]}},\"modes\":{\"m\":5},\"any\":{\"q\":[1.0,null]}}";
    value := value_of(t, Tables, TEXT);
    expect_equal(text_of(value), TEXT);
    expect_equal(table_find_pointer(table_find_pointer(*value.nested, "x"), "y").*[1], "2");
    expect_equal(table_find_pointer(*value.modes, "m").*, Mode.DARK);
    none := value_of(t, Tables, "{\"numbers\":{},\"nested\":{},\"any\":{}}");
    expect_equal(none.sizes.count, 0);
    expect_equal(text_of(none), "{\"numbers\":{},\"nested\":{},\"modes\":{},\"any\":{}}");

    expect_equal(problem_of(Tables, "{\"numbers\":{\"a\":1,\"b\":\"x\"}}"), "it.numbers.b: expected an integer, not a string (at byte 22)");
    expect_equal(problem_of(Tables, "{\"numbers\":[]}"), "it.numbers: expected an object, not an array (at byte 11)");
    expect_equal(problem_of(Tables, "{\"numbers\":null}"), "it.numbers: expected an object, not null (at byte 11)");
    expect_equal(problem_of(Tables, "{\"nested\":{\"x\":{\"y\":[1]}}}"), "it.nested.x.y[0]: expected a string, not a number (at byte 21)");
    expect_equal(problem_of(Table(string, int), "{\"a\":1,}"), "it: expected a key in quotes, not `}` (at byte 7)");

    // Each has its defaults.
    tolerant := value_of(t, Table(string, Tolerant), "{\"a\":{},\"b\":{\"a\":6}}");
    expect_equal(table_find_pointer(*tolerant, "a").a, 5);
    expect_equal(table_find_pointer(*tolerant, "b").b, "b");
} @test

// The test runner fails this on a leak or a wrong free.
tables_are_copied_and_freed_with_what_they_hold :: (t: *Test) {
    Row :: struct { id: int; tables: Tables; list: [] Table(string, string); fixed: [2] Table(string, int); grown: [..] Table(string, [] u8); plain: string; }
    row: Row;
    row.tables = value_of(t, Tables, "{\"numbers\":{\"a\":-1,\"\":4},\"sizes\":{\"s\":{\"WIDTH\":1,\"HEIGHT\":2}},\"nested\":{\"\":{},\"x\":{\"y\":[\"1\",\"2\"]}},\"modes\":{},\"any\":{\"q\":[1.0,\"z\"]}}");
    row.list = value_of(t, [] Table(string, string), "[{\"a\":\"b\",\"c\":\"\"},{}]");
    row.fixed = value_of(t, [2] Table(string, int), "[{\"a\":1},{\"b\":2}]");
    row.grown = value_of(t, [..] Table(string, [] u8), "[{\"a\":[1,2]}]");
    row.plain = "a literal";
    wanted := copy_string(text_of(row));
    defer free(wanted);
    copy := copy_row(row);
    reset_temporary_storage();
    for 1..64 memset(talloc(4096), 0xaa, 4096);
    expect_equal(text_of(copy), wanted);

    // It grows in the allocator it was copied with, whatever is around.
    {
        push_allocator(temp);
        for 0..200 table_set(*copy.tables.numbers, "", it);
        for 0..40  table_set(*copy.fixed[0], "", it);
    }
    table_set(*copy.tables.numbers, copy_string("another"), 5);
    expect_equal(copy.tables.numbers.count, 3);
    again := copy_row(copy);
    free_row(*copy);
    expect_equal(copy.tables.numbers.count, 0);
    free_row(*copy);
    expect_equal(table_find_pointer(*again.tables.numbers, "another").*, 5);
    expect_equal(table_find_pointer(*again.grown[0], "a").*[1], 2);
    {
        push_allocator(temp);
        for 1..20 array_add(*again.grown, .{});
    }
    free_row(*again);
} @test

// A table of other keys is only for a member that's left out of the JSON. It's copied as the struct it is, and a union not at all.
// Two such keys would be written as one, since JSON has only U+FFFD for both.
// The end of a path is the end, whatever comes after it in memory.
a_path_ends_where_it_ends :: (t: *Test) {
    value, _ := Ours.parse_json("{\"a\":1}",, temp);
    whole := "\"a\"";
    expect(Ours.json_find(*value, whole) != null);
    expect(Ours.json_find(*value, slice(whole, 0, 2)) == null);
    expect(Ours.json_find(*value, slice("\"a\\\"", 0, 3)) == null);
} @test

// Their names are never stored, so a rule may give two the same one.
flags_may_share_a_name_by_a_rule :: (t: *Test) {
    Shared :: struct { a: enum_flags u8 { Dark; DARK; }; @json(rename_all=lowercase)
    }
    PROBLEM :: #run Ours.json_problem(type_info(Shared), "S");
    expect_equal(PROBLEM, "");
} @test

keys_that_are_not_utf8_are_refused :: (t: *Test) {
    for string.["\xff", "a\xc3", "\xed\xa0\x80", "\xc0\xaf", "\xc3\xa9 and \xff"] {
        table: Table(string, int);
        table.allocator = temp;
        table_set(*table, "fine é \xf0\x9f\x98\x80", 1);
        _, problem := Ours.json_text(*table);
        expect_equal(problem, "");
        table_set(*table, it, 2);
        text:, problem = Ours.json_text(*table);
        expect(contains(problem, "a key of the table isn't UTF-8") && !text, problem);
        made, problem2 := Ours.make_json(table);
        expect(problem2.count > 0 && made.kind == .NULL, problem2);
    }
    table: Table(string, int);
    table.allocator = temp;
    table_set(*table, "a\x01\xff", 1);
    _, problem := Ours.json_text(*table, "it");
    expect_equal(problem, "it: a key of the table isn't UTF-8: \"a\\x01\\xff\"");
} @test

// Two names of one value are the same value, whatever they are written as.
two_names_of_one_value_may_be_renamed_alike :: (t: *Test) {
    Alias :: enum { Dark; DARK :: 0; LIGHT; }
    Row :: struct { a: Alias; @json(rename_all=lowercase)
                    b: Alias; @json(rename_all=lowercase,as_number)
                    c: Alias; }
    expect_equal(text_of(Row.{.DARK, .LIGHT, .LIGHT}), "{\"a\":\"dark\",\"b\":1,\"c\":\"LIGHT\"}");
} @test

ignored_and_anonymous_members_beside_a_table :: (t: *Test) {
    Row :: struct {
        table: Table(string, string);
        mine: string;                   @ignore
        my_table: Table(string, int);   @ignore
        struct { inner: string; tables: [] Table(string, int); }
        union { number: int; text: string; }
    }
    row: Row;
    row.mine = "a literal";
    row.inner = "borrowed";
    row.number = 5;
    row.my_table.allocator = temp;
    row.table.allocator = temp;
    table_set(*row.my_table, "a", 1);
    table_set(*row.table, "a", "b");
    tables: [1] Table(string, int);
    tables[0].allocator = temp;
    table_set(*tables[0], "x", 2);
    row.tables = tables;
    copy := copy_row(row);
    expect(copy.mine.data == row.mine.data && copy.my_table.entries.data == row.my_table.entries.data, "an @ignore member was copied");
    expect(copy.inner == "borrowed" && copy.inner.data != row.inner.data, "a member without a name wasn't copied");
    expect_equal(table_find_pointer(*copy.tables[0], "x").*, 2);
    expect_equal(copy.number, 5);
    free_row(*copy);
    expect_equal(copy.mine, "a literal");
    expect_equal(copy.my_table.count, 1);
    expect_equal(copy.inner, "");
    // What holds a table only in an @ignore member.
    Other :: struct { text: string; mine: Table(string, string); @ignore }
    other := copy_row(Other.{text = "x"});
    free_row(*other);
} @test

odd_neighbours_of_a_table_are_copied :: (t: *Test) {
    Row :: struct {
        table: Table(string, string);
        by_number: Table(int, int);
        either: union { table: Table(string, string); number: int; };
        twice: Table(string, string);
    }
    row: Row;
    row.by_number.allocator = temp;
    row.twice.allocator = temp;
    table_set(*row.by_number, 5, 6);
    row.either.number = 77;
    table_add(*row.twice, "a", "1");
    table_add(*row.twice, "a", "1");
    copy := copy_row(row);
    expect_equal(copy.either.number, 77);
    expect_equal(table_find_pointer(*copy.by_number, 5).*, 6);
    expect_equal(copy.twice.count, 2);
    expect_equal(table_find_pointer(*copy.twice, "a").*, "1");
    free_row(*copy);
    expect_equal(copy.either.number, 77);
} @test

// ---- What can't be stored ------------------------------------------------------------------------------------------

Union :: union { a: int; b: float; }
Inner_Pointer :: struct { deep: [] struct { next: *int; }; }
Overlaid :: struct { text: string; #overlay (text) bytes: [] u8; }
Codec :: struct { text: string; sql_encode :: (c: Codec) -> string { return c.text; } }
Looks_Like_A_Maybe :: struct(T: Type) { state: int; value: T; }
One_Of_Two :: struct @json(transparent) { a: int; b: int; }
Never_Empty :: struct { pair: [2] int; @json(skip_serializing_if=empty)
                        text: string = ""; @json(skip_serializing_if=empty)
}
Full_Of_Itself :: struct { a: int; again: [] Full_Of_Itself; me: *Full_Of_Itself; }
Nameless :: struct { a: int; union { b: int; c: float; } }

types_and_options_it_lacks_are_named :: (t: *Test) {
    check :: (t: *Test, $T: Type, wanted: string, loc := #caller_location) {
        PROBLEM :: #run Ours.json_problem(type_info(T), "User.prefs");
        expect_equal(PROBLEM, wanted, loc = loc);
    }
    check(t, Prefs, "");
    check(t, Node, "");
    check(t, Box, "");
    check(t, Cased, "");
    check(t, Never_Empty, "");
    expect_equal(text_of(Never_Empty.{}), "{\"pair\":[0,0]}");
    expect_equal(problem_of(Never_Empty, "{}"), "it: \"pair\" is missing (at byte 1)");
    check(t, Quaternion, "");
    check(t, Orm_Json, "");
    check(t, Tables, "");
    check(t, Table(int, string), "User.prefs: @json stores a Table whose keys are strings, and these are s64");
    check(t, Table(string, *int), "User.prefs[\"\"]: @json can't store a pointer (*s64)");
    check(t, *int, "User.prefs: @json can't store a pointer (*s64)");
    check(t, [] *int, "User.prefs[]: @json can't store a pointer (*s64)");
    A_Procedure :: #type () -> int;
    check(t, A_Procedure, "User.prefs: @json can't store a procedure (procedure () -> s64)");
    check(t, Any, "User.prefs: @json can't store an Any");
    check(t, Type, "User.prefs: @json can't store a Type");
    check(t, Union, "User.prefs: @json can't store a union, since nothing says which member is live");
    check(t, Inner_Pointer, "User.prefs.deep[].next: @json can't store a pointer (*s64)");
    check(t, Full_Of_Itself, "User.prefs.me: @json can't store a pointer (*Full_Of_Itself)");
    check(t, Apollo_Time, "User.prefs: @json can't store an Apollo_Time. Keep it in a column of its own, or store an s64");
    check(t, Overlaid, "User.prefs.bytes: it shares its memory with text, and one of them holds a string or an array");
    check(t, Codec, "User.prefs: Codec has sql_encode, so free_row leaves what it holds alone, and a string or array read from JSON would leak");
    check(t, One_Of_Two, "User.prefs: One_Of_Two: @json(transparent) needs a struct with exactly one member, stored both ways");
    check(t, Nameless, "User.prefs: Nameless.(a member without a name): @json stores members by name. Give it one");

    MEMBER :: "On a member, the options are rename=, alias=, default, skip, skip_serializing, skip_deserializing, skip_serializing_if=empty, skip_serializing_if=zero, skip_serializing_if=null, flatten, as_number, and rename_all= for the names of an enum";
    STRUCT :: "On a struct, the options are rename_all=, default, deny_unknown_fields and transparent";
    #insert -> string {
        Case :: struct { body: string; problem: string; }
        cases := Case.[
            .{"{ a: int; @json(with=dollars)\n }", "S.a: the option `with` of @json isn't supported. %MEMBER"},
            .{"{ a: int; @json(tag=kind)\n }", "S.a: the option `tag` of @json isn't supported. %MEMBER"},
            .{"{ a: int; @json(content=c)\n }", "S.a: the option `content` of @json isn't supported. %MEMBER"},
            .{"{ a: int; @json(untagged)\n }", "S.a: the option `untagged` of @json isn't supported. %MEMBER"},
            .{"{ a: int; @json(tags=a)\n }", "S.a: the option `tags` of @json isn't supported. %MEMBER"},
            .{"{ a: int; @json(rename_all=camelCase)\n }", "S.a: @json(rename_all) on a member is for an enum, and this is a s64"},
            .{"{ a: Size; @json(rename_all=camelCase)\n }", "S.a: @json(rename_all) on a member is for an enum, and this is a struct (Size)"},
            .{"{ a: Mode; @json(rename_all=Camel)\n }", "S.a: @json(rename_all=Camel): the rules are camelCase, snake_case, kebab-case, PascalCase, SCREAMING_SNAKE_CASE, SCREAMING-KEBAB-CASE, lowercase, UPPERCASE"},
            .{"{ a: Mode; @json(rename_all=camelCase,rename_all=camelCase)\n }", "S.a: @json(rename_all=) twice"},
            .{"{ a: int; @json(default,renam=b)\n }", "S.a: the option `renam` of @json isn't supported. %MEMBER"},
            .{"{ a: int; @json(skip_serializing_if=null)\n }", "S.a: @json(skip_serializing_if=null) is for an Orm_Json, and this is a s64"},
            .{"{ a: int; @json(skip_serializing_if=never)\n }", "S.a: @json(skip_serializing_if=never) isn't supported. The choices are empty, zero and null"},
            .{"{ a: Orm_Json; @json(flatten)\n }", "S.a: @json(flatten) is for a struct with members of its own, and the keys of a struct (Orm_Json) are only known when it runs"},
            .{"{ a: Table(string, int); @json(flatten)\n }", "S.a: @json(flatten) is for a struct with members of its own, and the keys of a struct (Table(Key_Type=string, Value_Type=s64)) are only known when it runs"},
            .{"{ a: enum { Dark; DARK; }; @json(rename_all=lowercase)\n }", "S.a: @json(rename_all=lowercase) gives .Dark and .DARK the same name, \"dark\", so one would be read as the other"},
            .{"{ a: [] Table(string, enum { LIGHT; DARK_RED; Dark_Red; }); @json(rename_all=kebab-case)\n }", "S.a: @json(rename_all=kebab-case) gives .DARK_RED and .Dark_Red the same name, \"dark-red\", so one would be read as the other"},
            .{"{ a: Orm_Json = .{kind = .BOOL}; @json(skip_serializing_if=null)\n }", "S.a: @json(skip_serializing_if=null) needs an initializer that is null too, or a value left out would read as something else"},
            .{"{ a: int; @json(skip_serializing_if)\n }", "S.a: @json(skip_serializing_if=) isn't supported. The choices are empty, zero and null"},
            .{"{ a: int; @json(skip_serializing_if=empty)\n }", "S.a: @json(skip_serializing_if=empty) is for a string, an array or a table, and this is a s64"},
            .{"{ a: string; @json(skip_serializing_if=zero)\n }", "S.a: @json(skip_serializing_if=zero) is for a number, a bool or an enum, and this is a string"},
            .{"{ a: string = \"x\"; @json(skip_serializing_if=empty)\n }", "S.a: @json(skip_serializing_if=empty) needs an initializer that is empty too, or a value left out would read as something else"},
            .{"{ a: int = 256; @json(skip_serializing_if=zero)\n }", "S.a: @json(skip_serializing_if=zero) needs an initializer that is zero too, or a value left out would read as something else"},
            .{"{ a: int; @json(as_number)\n }", "S.a: @json(as_number) on a member is for an enum, and this is a s64"},
            .{"{ a: int; @json(flatten)\n }", "S.a: @json(flatten) is for a struct, and this is a s64"},
            .{"{ a: Size; @json(flatten,rename=b)\n }", "S.a: with @json(flatten) there is no value of its own, so only default goes with it"},
            .{"{ a: User_Id; @json(flatten)\n }", "S.a: User_Id is @json(transparent), so it has no members to flatten"},
            .{"{ a: int; @json(rename)\n }", "S.a: @json(rename=) needs a name, as in @json(rename=fontSize)"},
            .{"{ a: int; @json(rename=b,rename=c)\n }", "S.a: @json(rename=) twice. For a second key to read, use alias="},
            .{"{ a: int; @json(default=5)\n }", "S.a: @json(default) takes no value"},
            .{"{ a: int; @json(skip=no)\n }", "S.a: @json(skip) takes no value"},
            .{"{ a: int; @json(rename=b)\n b: int; }", "S.b: the key \"b\" is also a's"},
            .{"{ a: int; b: int; @json(alias=a)\n }", "S.b: the key \"a\" is also a's"},
            .{"{ width: int; @json(rename=WIDTH)\n s: Size; @json(flatten)\n }", "S.s.width: the key \"WIDTH\" is also width's"},
            .{"{ a: int; @ignore\n }", "S.a: @ignore is for a column of its own. Inside a @json struct, write @json(skip)"},
            .{"@json(rename=b) { a: int; }", "S: the option `rename` of @json isn't supported. %STRUCT"},
            .{"@json(camelCase) { a: int; }", "S: the option `camelCase` of @json isn't supported. %STRUCT"},
            .{"@json(rename_all=Camel) { a: int; }", "S: @json(rename_all=Camel): the rules are camelCase, snake_case, kebab-case, PascalCase, SCREAMING_SNAKE_CASE, SCREAMING-KEBAB-CASE, lowercase, UPPERCASE"},
            .{"@json(transparent) { a: struct { b: int; }; @json(flatten)\n }", "S: @json(transparent) needs a struct with exactly one member, stored both ways"},
            .{"@json(transparent) { a: int; @json(rename=x)\n }", "S.a: S is @json(transparent), so this has no key and is never left out. Only as_number and rename_all= do something here"},
            .{"@json(transparent) { a: int; @json(alias=x)\n }", "S.a: S is @json(transparent), so this has no key and is never left out. Only as_number and rename_all= do something here"},
            .{"@json(transparent) { a: int; @json(default)\n }", "S.a: S is @json(transparent), so this has no key and is never left out. Only as_number and rename_all= do something here"},
            .{"@json(transparent) { a: int; @json(skip_serializing_if=zero)\n }", "S.a: S is @json(transparent), so this has no key and is never left out. Only as_number and rename_all= do something here"},
            .{"@json(transparent,deny_unknown_fields) { a: int; }", "S: with @json(transparent) there is no object, so no other option goes with it"},
            .{"@json(transparent,default) { a: int; }", "S: with @json(transparent) there is no object, so no other option goes with it"},
            .{"@json(rename_all=camelCase) @json(transparent) { a: int; }", "S: with @json(transparent) there is no object, so no other option goes with it"},
            .{"@json(default=1) { a: int; }", "S: @json(default) takes no value"},
        ];
        b: String_Builder;
        for cases {
            problem := replace(it.problem, "\"", "\\\"");
            problem = replace(problem, "%MEMBER", "%1");
            problem = replace(problem, "%STRUCT", "%2");
            print_to_builder(*b, "{\nS :: struct %1\ncheck(t, S, tprint(\"User.prefs: %2\", MEMBER, STRUCT));\n}\n", it.body, problem);
        }
        return builder_to_string(*b);
    };
} @test

// `a.b`, `["key"]` and `[2]`, as a filter writes them.
steps_in :: (path: string) -> [] Ours.Json_Path_Step {
    steps: [..] Ours.Json_Path_Step;
    i := 0;
    while i < path.count {
        step: Ours.Json_Path_Step;
        if path[i] == #char "[" {
            end := i;
            while path[end] != #char "]" end += 1;
            inside := slice(path, i + 1, end - i - 1);
            if inside[0] == #char "'" {
                step.kind = .KEY;
                step.name = slice(inside, 1, inside.count - 2);
            } else {
                step.kind = .INDEX;
                step.index = string_to_int(inside);
            }
            i = end + 1;
        } else {
            if path[i] == #char "." i += 1;
            end := i;
            while end < path.count && path[end] != #char "." && path[end] != #char "[" end += 1;
            step.name = slice(path, i, end - i);
            i = end;
        }
        array_add(*steps, step);
    }
    return steps;
}

Stored :: struct {
    extra: Orm_Json;
    limits: Table(string, Size);
    rows: [] [2] int;
    font: int;          @json(rename=font-size)
    quote: int;         @json(rename="it's")
    mode: Mode;
    number: Mode;       @json(as_number)
    size: Size;         @json(flatten)
    inner: Size;
    owner: User_Id;
    secret: int;        @json(skip)
    in: int;            @json(skip_serializing)
    out: int;           @json(skip_deserializing)
    ninth: int;         @json(rename=9th)
    night: Night;       @json(rename_all=kebab-case)
    hard: int;          @json(rename="a\\b")
}

paths_into_stored_json :: (t: *Test) {
    check :: (t: *Test, $path: string, wanted: string, number := false, loc := #caller_location) {
        ANSWER :: #run -> string {
            sql, found, enums, problem := Ours.json_sql_path(type_info(Stored), steps_in(path));
            return ifx problem then problem else tprint("%1%2%3", sql, ifx enums == .NUMBERS then " by number" else "", ifx found then "" else " of any type");
        };
        expect_equal(ANSWER, tprint("%1%2", wanted, ifx number then " by number" else ""), loc = loc);
    }
    check(t, "font", "$.\"font-size\"");
    check(t, "quote", "$.\"it''s\"");
    check(t, "mode", "$.mode");
    check(t, "number", "$.number", true);
    check(t, "size.width", "$.WIDTH");
    check(t, "inner.width", "$.inner.WIDTH");
    check(t, "owner.value", "$.owner");
    check(t, "size", "Stored.size is `flatten`, so it isn't a value of its own. Name one of its members");
    check(t, "secret", "Stored.secret is left out by its @json note, so it isn't stored");
    check(t, "hard", "Stored.hard has a key that SQLite's paths can't name");
    check(t, "in", "Stored.in is left out by its @json note, so it isn't stored");
    check(t, "out", "$.out");
    check(t, "ninth", "$.\"9th\"");
    check(t, "night", "$.night");
    check(t, "nope", "Stored has no field `nope`");
    check(t, "extra", "$.extra of any type");
    check(t, "extra.a b.c", "$.extra.\"a b\".c of any type");
    check(t, "extra['it s'][3].x", "$.extra.\"it s\"[3].x of any type");
    check(t, "extra['']", "$.extra.\"\" of any type");
    check(t, "extra['a\"b']", "\"a\"b\" is a key that SQLite's paths can't name");
    check(t, "limits['cpu'].width", "$.limits.cpu.WIDTH");
    check(t, "limits['the cpu'].width", "$.limits.\"the cpu\".WIDTH");
    check(t, "limits.cpu", "Table(Key_Type=string, Value_Type=Size) is a table, so write its key in brackets: [\"cpu\"]");
    check(t, "rows[2][1]", "$.rows[2][1]");
    check(t, "rows.count", "`[] [2] s64` is an array, so it has no field `count`");
    check(t, "font[1]", "`s64` is not an array, so it has no item 1");
    check(t, "font['x']", "`s64` is not a table, so it has no key \"x\"");
    check(t, "font.x", "`s64` is not a struct, so it has no field `x`");
} @test

// ---- Damage --------------------------------------------------------------------------------------------------------

Everything :: struct {
    prefs: Prefs;
    nodes: [] Node;
    floats: [..] float32;
    double: float64;
    names: [] string;
    enums: Enums;
    noted: Noted;
    box: Box;
    many: [2] Tolerant;
    any: Orm_Json;
    anys: Table(string, Orm_Json);
    numbers: Table(string, int);
}

FUZZ :: 20_000;

// Whatever the text, the reader answers, and what it accepts it can write and read again as the same value.
damaged_text_is_never_trouble :: (t: *Test) {
    r := Random.{21};
    good, bad := 0;
    for round: 1..FUZZ {
        mark := get_temporary_storage_mark();
        defer set_temporary_storage_mark(mark);
        value: Everything;
        fill(*r, type_info(Everything), *value);
        text := damaged(*r, text_of(value));
        out: Everything;
        problem := Ours.json_read(text, *out, "it");
        if problem {
            bad += 1;
            at := find_index_from_right(problem, #char "(");
            expect(at > 0 && begins_with(problem, "it"), problem);
            number, ok := string_to_int(slice(problem, at + 9, problem.count - at - 10));
            expect(ok && number >= 0 && number <= text.count, problem);
            continue;
        }
        good += 1;
        again: Everything;
        written, trouble := Ours.json_text(*out);
        expect(!trouble, trouble);
        expect_equal(Ours.json_read(written, *again, "it"), "");
        // These are written and never read, or the other way round.
        again.noted.in = out.noted.in;
        // Left out as a zero, -0 comes back as 0.
        if out.noted.zoom == 0 out.noted.zoom = 0;
        expect(same(type_info(Everything), *out, *again), text);
    }
    log(t, tprint("% read, % refused", good, bad));
    expect(good > FUZZ / 20 && bad > FUZZ / 20, tprint("% read, % refused", good, bad));
} @test

every_cut_is_refused :: (t: *Test) {
    r := Random.{4};
    for 1..20 {
        value: Everything;
        fill(*r, type_info(Everything), *value);
        text := text_of(value);
        for 0..text.count - 1 {
            mark := get_temporary_storage_mark();
            defer set_temporary_storage_mark(mark);
            problem := problem_of(Everything, slice(text, 0, it));
            if !problem fail(t, tprint("read % of % bytes", it, text.count));
        }
        reset_temporary_storage();
    }
} @test
