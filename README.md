# zshortuuid

使用 Zig 0.17.0 / 0.17.1 对 [`lithammer/shortuuid`](https://github.com/lithammer/shortuuid) 的高性能移植。

默认字母表为：

```text
23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz
```

UUID 的 16 个字节按大端解释为 128 位整数，再转换为最显著位在前的 base57。默认结果固定为 22 个字符，编码与解码热路径不分配堆内存。

## 兼容范围

- `New` / UUIDv4：密码学安全随机数，122 个随机位。
- UUIDv7：与 Go 标准库一致的 60 位单调时间戳，同毫秒内严格有序。
- UUIDv5：`SHA-1(namespace || name)`，支持 DNS、URL、OID、X.500 命名空间。
- 默认 base57 快路径。
- 自定义字母表：按 Unicode code point 排序、去重，支持 ASCII 和多字节 UTF-8。
- 解码错误：非法字符与 128 位溢出。
- 短输入解码：缺失的高位按零补齐；解码本身不验证 shortuuid 的长度或版本。
- UUID 文本解析与格式化。

## 使用

```zig
const std = @import("std");
const shortuuid = @import("zshortuuid");

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    // 返回 [22]u8，不进行堆分配。
    var id = try shortuuid.newV7(io);
    std.debug.print("{s}\n", .{&id});

    // 解码为 RFC 9562 的 16 个网络序字节。
    const uuid = try shortuuid.decode(&id);
    _ = try shortuuid.encode(uuid, &id);
}
```

显式选择版本：

```zig
const random_v4 = try shortuuid.newV4(io);
const ordered_v7 = try shortuuid.newV7(io);
const named_v5 = shortuuid.newV5(shortuuid.name_space_dns, "example.com");
const raw_v5 = shortuuid.uuidV5(shortuuid.name_space_dns, "example.com");
```

`NewWithNamespace` 对应 `http://` / `https://`（忽略大小写）使用 URL 命名空间，其他名称使用 DNS 命名空间；空名称仍生成随机 UUIDv4：

```zig
const id = try shortuuid.newWithNamespace(io, "example.com");
```

## 自定义字母表

```zig
const allocator = init.arena.allocator();
var encoder = try shortuuid.Encoder.init(allocator, "0123456789abcdef");
defer encoder.deinit(allocator);

var buffer: [32]u8 = undefined;
const encoded = try encoder.encode(raw_v5, &buffer);
// cfbff0d193755685968c48ce8b15ae17

const decoded = try encoder.decode(encoded);
```

编码器会排序并去重，因此字母表顺序不影响结果。至少需要两个不同字符。多字节字母表的缓冲区大小应使用 `encoder.encodedCapacity()`：

```zig
var encoder = try shortuuid.Encoder.init(allocator, "うえおなにぬねのウエオナニヌネノ");
defer encoder.deinit(allocator);

const encoded = try encoder.encodeAlloc(raw_v5, allocator);
defer allocator.free(encoded);
```

如果每次调用都重新准备字母表，可使用：

```zig
const encoded = try shortuuid.newWithAlphabet(io, allocator, "0123456789abcdef");
defer allocator.free(encoded);
```

需要自定义编码协议时，实现 `encode` / `decode` 并通过 `EncoderInterface.from(&value)` 接入：

```zig
const interface = shortuuid.EncoderInterface.from(&my_encoder);
const encoded = try shortuuid.newWithEncoder(io, interface, &buffer);
```

## 解码与校验

`decode` 接受空输入和短输入，并在左侧补零。因此它不是 shortuuid 有效性检查：

```zig
const valid_len = encoded.len == 22; // 默认 base57
```

非法字符返回 `error.InvalidCharacter`，超过 128 位的值返回 `error.OutOfRange`，输出缓冲区过小返回 `error.OutputTooSmall`。

## 性能设计

- 默认编码：固定 22 字节调用方缓冲区，`10 + 10 + 2` 位组转换，base57 除法为编译期常量。
- 默认解码：10 位一组累积到 `u64`，再折叠到 128 位，并检查溢出。
- x86_64：128/64 除法使用与 Go `math/bits.Div64` 等价的两条硬件 `divq`，避免 Zig 通用 `u128` 除法的 `__udivti3` 调用；其他架构使用可移植回退。
- ASCII 自定义字母表：256 字节反向查找表。
- 多字节自定义字母表：预编码 UTF-8 字节，紧凑码点范围使用直接查表，较大范围使用二分查找。
- UUIDv7：锁仅保护单调时间戳状态，随机数获取在锁外进行。

## 构建与测试

```sh
zig build test -Doptimize=ReleaseSafe
zig build test -Doptimize=ReleaseFast
zig build bench -Doptimize=ReleaseFast
```

测试直接复用上游 Go 测试的数据与行为：

- `tests/go_vectors.zig`：116 组默认编码/解码向量。
- `tests/go_goldens.zig`：UUIDv5 与自定义/Unicode 字母表 golden。
- 独立 256 位测试 oracle：覆盖分组刷新、部分尾组、前导零和溢出。
- 精确编码长度：覆盖 base 2 到 4096。
- UUIDv4/v7 版本位、variant、时间戳、1000 次严格排序。
- 分配失败与内存泄漏由 `std.testing.allocator` 检查。

向量来源：`lithammer/shortuuid` master，commit `5cb5511e44174959c8bb18d13b67ef8cca52adb1`。

## 许可证

MIT。原始版权归 Peter Lithammer；详见 `LICENSE`。
