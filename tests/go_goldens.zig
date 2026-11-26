// Custom-alphabet and name-based vectors from upstream shortuuid_test.go.
pub const NameVector = struct {
    namespace: [:0]const u8,
    name: [:0]const u8,
    shortuuid: [:0]const u8,
};

pub const name_vectors = [_]NameVector{
    .{ .namespace = "6ba7b810-9dad-11d1-80b4-00c04fd430c8", .name = "example.com/", .shortuuid = "kueUMiGUbGccYhpZK8Czat" },
    .{ .namespace = "6ba7b811-9dad-11d1-80b4-00c04fd430c8", .name = "http://www.example.com/", .shortuuid = "nzUQAfy7CW4Dd4kzLguPSV" },
    .{ .namespace = "6ba7b812-9dad-11d1-80b4-00c04fd430c8", .name = "1.2.840.113549", .shortuuid = "HVizdopCKiLaGoTrVJrg9r" },
    .{ .namespace = "6ba7b814-9dad-11d1-80b4-00c04fd430c8", .name = "CN=example,O=org", .shortuuid = "KhUvFAV6shUNnwRqBDuz8i" },
    .{ .namespace = "6ba7b810-9dad-11d1-80b4-00c04fd430c8", .name = "うえおなにぬねのウエオナニヌネノうえおなにぬねのウエオナニヌネノ", .shortuuid = "Mp2Q7GQSRYnoDZyCtGttDg" },
    .{ .namespace = "6ba7b810-9dad-11d1-80b4-00c04fd430c8", .name = "う", .shortuuid = "dTbaUbVKrhNkkZKEwZxLqa" },
};

pub const AlphabetVector = struct {
    alphabet: [:0]const u8,
    uuid: [:0]const u8,
    shortuuid: [:0]const u8,
};

pub const alphabet_vectors = [_]AlphabetVector{
    .{
        .alphabet = "うえおなにぬねのウエオナニヌネノ",
        .uuid = "00000000-0000-0000-0000-000000000000",
        .shortuuid = "うううううううううううううううううううううううううううううううう",
    },
    .{
        .alphabet = "うえおなにぬねのウエオナニヌネノ",
        .uuid = "00000000-0000-0000-8000-000000000000",
        .shortuuid = "ううううううううううううううううウううううううううううううううう",
    },
    .{
        .alphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxおネ",
        .uuid = "e9ae9ba7-4fb1-4a6d-bbca-5315ed438374",
        .shortuuid = "jatbjAAgXfcYe5sMSXGCAお",
    },
    .{
        .alphabet = "うえ",
        .uuid = "bcee4c4f-cee8-4413-8f10-0f68d75c797b",
        .shortuuid = "えうええええううえええうえええううえううええうううえううええええええううえええうえええうえううううえうううえうううううえううえええうううええええうううえううううううううええええうええうえうううええうえうえええうえうえええうううええええううえうええええうええ",
    },
    .{
        .alphabet = "21345687654123456",
        .uuid = "13ef31aa-934b-4f37-93b3-6e3ef30148e2",
        .shortuuid = "1348474176355756628268227744454847411355453",
    },
    .{
        .alphabet = "うえおなにぬねのウエオナニヌネノ",
        .uuid = "13ef31aa-934b-4f37-93b3-6e3ef30148e2",
        .shortuuid = "えなネノなえオオエなにナにノなのエなナなねネなネノなうえにウネお",
    },
};
