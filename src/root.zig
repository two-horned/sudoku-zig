const std = @import("std");

fn FastUInt(comptime width: usize) type {
    if (width <= @bitSizeOf(usize)) return usize;
    const bit_bits = @bitSizeOf(usize) - @clz(width - 1);
    return @Int(.unsigned, @shlExact(1, bit_bits));
}

const FastU9 = FastUInt(9);
const FastU81 = FastUInt(81);

const lookup = b: {
    var tmp: [81][4]u8 = undefined;
    for (0..3) |i| for (0..3) |j| for (0..3) |k| for (0..3) |l| {
        const row = 3 * i + k;
        const col = 3 * j + l;
        const sqr = 3 * i + j;
        const ant = 3 * k + l;
        tmp[27 * i + 3 * j + 9 * k + l] = .{ row, col, sqr, ant };
    };
    break :b tmp;
};

const rev_lookup = b: {
    var tmp: [3][9][9]u8 = undefined;
    for (0..81) |idx| {
        const i, const j, const k, const l = lookup[idx];
        tmp[0][i][j] = idx;
        tmp[1][j][i] = idx;
        tmp[2][k][l] = idx;
    }
    break :b tmp;
};

const ray_maker = b: {
    var tmp: [8]FastU9 = @splat(0);
    for (0..8) |i| {
        var f = i;
        while (f != 0) : (f &= f - 1) {
            const c = @ctz(f);
            tmp[i] ^= @shlExact(0b111, 3 * c);
        }
    }
    break :b tmp;
};

const mini_lookup = b: {
    var tmp: [9][2]u8 = undefined;
    for (0..9) |i| tmp[i] = .{ i / 3, i % 3 };
    break :b tmp;
};

fn get_ray_r(mask: FastU9, i: usize) FastU9 {
    const j = 0b111 & mask >> @intCast(3 * i);
    return ray_maker[j];
}

fn get_ray_c(mask: FastU9, i: usize) FastU9 {
    return 0b111 * (0b1001001 & mask >> @intCast(i));
}

fn get_yar_r(mask: FastU9, i: usize) FastU9 {
    return 0b1001001 * (0b111 & mask >> @intCast(3 * i));
}

const EvalError = error{Unsolvable};

const ShowKinds = union(enum) {
    pickidx: struct { u8, FastU9 },
    pickval: struct { [2]u8, FastU9 },
    failed,
    solved,
};

fn translate(vht: [2]u8, idx: usize) struct { usize, usize } {
    const ht, const id = vht;
    const val, const hi, _, _ = lookup[id];
    const true_idx = rev_lookup[ht][hi][idx];
    return .{ true_idx, val };
}

pub const Game = struct {
    board: [81]u8 = undefined,
    frees: [4]FastU81 = @splat(0x1FFFFFFFFFFFFFFFFFFFF),
    occupied: [3][9]FastU9 = @splat(@splat(0x1FF)),
    house_masks: [3][9]FastU9 = @splat(@splat(0x1FF)),
    value_masks: [9][3]FastU9 = @splat(@splat(0x1FF)),

    const Self = @This();

    pub fn choose(self: *Self, idx: usize, val: usize) void {
        self.board[idx] = @as(u8, @intCast(val));
        self.frees[3] ^= @as(FastU81, 1) << @intCast(idx);
        const one = @as(FastU9, 1);
        const mask = one << @intCast(val);
        const houses = lookup[idx];
        inline for (0..3) |ht| {
            const hi = houses[ht];
            self.frees[ht] ^= @as(FastU81, 1) << @intCast(hi * 9 + val);
            self.house_masks[ht][hi] ^= mask;
            self.value_masks[val][ht] ^= one << @intCast(hi);
            self.occupied[ht][hi] ^= one << @intCast(houses[ht ^ 1]);
        }
    }

    fn choose_alt(self: *Self, vht: [2]u8, idx: usize) [2]usize {
        const ht, const id = vht;
        const hi, const val, _, _ = lookup[id];
        const true_idx = rev_lookup[ht][hi][idx];
        self.choose(true_idx, val);
        return .{ true_idx, val };
    }

    fn showbestfree(self: *const Self) ShowKinds {
        var best_value: ShowKinds = .solved;
        var best_weight: usize = 10;
        {
            var f = self.frees[3];
            while (f != 0) : (f &= f - 1) {
                const i = @ctz(f);
                const c = self.candidates(i);
                if (c == 0) return .failed;
                if (c & (c - 1) == 0) return ShowKinds{ .pickidx = .{ @intCast(i), c } };
                if (best_weight > 2) {
                    const w = @popCount(c);
                    if (w < best_weight) {
                        best_weight = w;
                        best_value = ShowKinds{ .pickidx = .{ @intCast(i), c } };
                    }
                }
            }
        }
        inline for (0..3) |t| {
            var f = self.frees[t];
            while (f != 0) : (f &= f - 1) {
                const i = @ctz(f);
                const c = self.pos_indices(t, i);
                if (c == 0) return .failed;
                if (c & (c - 1) == 0) return ShowKinds{ .pickval = .{ .{ t, @intCast(i) }, c } };
                if (best_weight > 2) {
                    const w = @popCount(c);
                    if (w < best_weight) {
                        best_weight = w;
                        best_value = ShowKinds{ .pickval = .{ .{ t, @intCast(i) }, c } };
                    }
                }
            }
        }
        return best_value;
    }

    fn candidates(self: *const Self, idx: usize) FastU9 {
        const i, const j, const k, _ = lookup[idx];
        return self.house_masks[0][i] & self.house_masks[1][j] & self.house_masks[2][k];
    }

    fn pos_indices(self: *const Self, comptime ht: usize, id: usize) FastU9 {
        const hi, const val, _, _ = lookup[id];
        const rwhi, const clhi = mini_lookup[hi];
        return self.occupied[ht][hi] &
            switch (ht) {
                0 => self.value_masks[val][1] &
                    get_ray_r(self.value_masks[val][2], rwhi),
                1 => self.value_masks[val][0] &
                    get_ray_c(self.value_masks[val][2], rwhi),
                2 => get_ray_r(self.value_masks[val][0], rwhi) &
                    get_yar_r(self.value_masks[val][1], clhi),
                else => unreachable,
            };
    }

    pub fn eval(self: *Self) EvalError!void {
        const sbf = self.showbestfree();
        switch (sbf) {
            .solved => return,
            .failed => return error.Unsolvable,
            .pickidx => |ok| {
                const idx, var cands = ok;
                while (cands != 0) : (cands &= cands - 1) {
                    const c = @ctz(cands);
                    self.choose(idx, c);
                    self.eval() catch {
                        self.choose(idx, c);
                        continue;
                    };
                    return;
                }
            },
            .pickval => |ok| {
                const vti, var cands = ok;
                while (cands != 0) : (cands &= cands - 1) {
                    const c = @ctz(cands);
                    const idx, const val = self.choose_alt(vti, c);
                    self.eval() catch {
                        self.choose(idx, val);
                        continue;
                    };
                    return;
                }
            },
        }
        return error.Unsolvable;
    }
};
