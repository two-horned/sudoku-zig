const std = @import("std");

fn FastUInt(comptime width: usize) type {
    if (width <= @bitSizeOf(usize)) return usize;
    const bit_bits = @bitSizeOf(usize) - @clz(width - 1);
    return @Int(.unsigned, 2 << bit_bits);
}

const FastU9 = FastUInt(9);
const FastU81 = FastUInt(81);

const lookup = b: {
    var tmp: [81][4]u8 = undefined;
    for (0..3) |i| for (0..3) |j| for (0..3) |k| for (0..3) |l| {
        const row = i * 3 + k;
        const col = j * 3 + l;
        const sqr = i * 3 + j;
        const ant = k * 3 + l;
        tmp[i * 27 + j * 3 + k * 9 + l] = .{ row, col, sqr, ant };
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
    var tmp: [8]FastU9 = @splat(0x1FF);
    for (0..8) |i| {
        var f = i;
        while (f != 0) {
            const c = @ctz(f);
            f &= f - 1;
            tmp[7 - i] ^= 0b111 << 3 * c;
        }
    }
    break :b tmp;
};

const yar_maker = b: {
    var tmp: [8]FastU9 = @splat(0x1FF);
    for (0..8) |i| tmp[7 - i] ^= i ^ (i << 3) ^ (i << 6);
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
    const j = 0b111 & 0b10101 * (0b100100100 & mask << @intCast(2 - i)) >> 6;
    return ray_maker[j];
}

fn get_yar_r(mask: FastU9, i: usize) FastU9 {
    const j = 0b111 & mask >> @intCast(3 * i);
    return yar_maker[j];
}

const EvalError = error{Unsolvable};

const ShowKinds = union(enum) {
    pickidx: struct { u8, FastU9 },
    pickval: struct { [2]u8, FastU9 },
    failed,
    solved,
};

pub const Game = struct {
    board: [81]u8 = undefined,
    frees: [4]FastU81 = @splat(0x1FFFFFFFFFFFFFFFFFFFF),
    occupied: [3][9]FastU9 = @splat(@splat(0x1FF)),
    house_masks: [3][9]FastU9 = @splat(@splat(0x1FF)),
    value_masks: [9][3]FastU9 = @splat(@splat(0x1FF)),
    valid_cache_entries: [4]FastU81 = @splat(0),
    candidate_cache: [81]FastU9 = undefined,
    pos_indices_cache: [3][9][9]FastU9 = undefined,

    pub fn choose(self: *Game, idx: usize, val: usize) void {
        self.board[idx] = @as(u8, @intCast(val));
        self.update_masks(idx, val);
    }

    fn choose_alt(self: *Game, vht: [2]u8, idx: usize) [2]usize {
        const ht, const id = vht;
        const hi, const val, _, _ = lookup[id];
        const true_idx = rev_lookup[ht][hi][idx];
        self.choose(true_idx, val);
        return .{ true_idx, val };
    }

    fn update_masks(self: *Game, idx: usize, val: usize) void {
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

    fn showbestfree(self: *const Game) ShowKinds {
        var best_value: ShowKinds = .solved;
        var best_weight: usize = 10;
        {
            var f = self.frees[3];
            while (f != 0) : (f &= f - 1) {
                const i = @ctz(f);
                const c = self.candidates(i);
                if (c == 0) return .failed;
                if (c & (c - 1) == 0) return ShowKinds{ .pickidx = .{ i, c } };
                if (best_weight > 2) {
                    const w = @popCount(c);
                    if (w < best_weight) {
                        best_weight = w;
                        best_value = ShowKinds{ .pickidx = .{ i, c } };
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
                if (c & (c - 1) == 0) return ShowKinds{ .pickval = .{ .{ t, i }, c } };
                if (best_weight > 2) {
                    const w = @popCount(c);
                    if (w < best_weight) {
                        best_weight = w;
                        best_value = ShowKinds{ .pickval = .{ .{ t, i }, c } };
                    }
                }
            }
        }
        return best_value;
    }

    fn candidates(self: *const Game, idx: usize) FastU9 {
        const i, const j, const k, _ = lookup[idx];
        return self.house_masks[0][i] & self.house_masks[1][j] & self.house_masks[2][k];
    }

    fn pos_indices(self: *const Game, comptime ht: usize, id: usize) FastU9 {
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

    pub fn eval(self: *Game) EvalError!void {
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

fn Buckets(length: usize, max_weight: usize) type {
    return struct {
        weights: [length]usize,
        buckets: [length]usize,
        bucket_heads: [max_weight + 1]usize,
        bucket_index: [length]usize,

        const Self = @This();

        pub fn init(weight_fn: *const fn (usize) usize) Self {
            var self: Self = undefined;
            for (0..length) |i| self.weights[i] = weight_fn(i);
            var counts: @TypeOf(self.bucket_heads) = @splat(0);
            for (self.weights) |w| counts[w] += 1;
            {
                var acc = 0;
                for (counts, self.bucket_heads) |c, *bh| {
                    bh = acc;
                    acc += c;
                }
            }
            for (self.weights, 0..) |w, i| {
                const c = counts[w];
                const bh = self.bucket_heads[w];
                self.buckets[bh + c - 1] = i;
                counts[w] -= 1;
            }
            for (self.buckets, 0..) |b, i| self.bucket_index[b] = i;
            return self;
        }

        pub fn delete_min(self: *Self) usize {
            const min = self.buckets[self.bucket_heads[0]];
            const w = self.weights[min];
            {
                var i = w;
                while (i > 0) : (i -= 1) self.bucket_heads[i] += 1;
            }
            self.bucket_heads[0] += 1;
            return min;
        }

        pub fn delete(self: *Self, idx: usize) void {
            const w = self.weights[idx];
            const bh = self.buffer_head[0];
            for (0..w) |_| self.decrease(idx);
            self.swap(idx, bh);
            self.bucket_heads[0] += 1;
            self.weights[idx] = w;
        }

        pub fn revive(self: *Self, idx: usize) void {
            const w = self.weights[idx];
            const bt = self.bucket_heads[0] - 1;
            self.swap(idx, bt);
            self.bucket_heads[0] -= 1;
            self.weights[idx] = 0;
            for (0..w) |_| self.increase(idx);
        }

        pub fn is_deleted(self: *const Self, idx: usize) bool {
            const w = self.weights[idx];
            const bi = self.bucket_index[idx];
            const bh = self.bucket_heads[w];
            return bh <= bi;
        }

        pub fn weight(self: *const Self, idx: usize) usize {
            return self.weights[idx];
        }

        inline fn swap(self: *Self, idx: usize, bts: usize) void {
            const bi = self.bucket_index[idx];
            const bucket_content = self.buckets[bts];
            self.buckets[bi] = bucket_content;
            self.buckets[bts] = idx;
            self.bucket_index[bucket_content] = bi;
            self.bucket_index[idx] = bts;
        }

        pub fn decrease(self: *Self, idx: usize) void {
            const w = self.weights[idx];
            const bh = self.bucket_heads[w];
            self.swap(idx, bh);
            self.bucket_heads[w] += 1;
            self.weights[idx] -= 1;
        }

        pub fn increase(self: *Self, idx: usize) void {
            const wn = self.weights[idx] + 1;
            const bt = self.bucket_heads[wn] - 1;
            self.swap(idx, bt);
            self.bucket_heads[wn] -= 1;
            self.weights[idx] += 1;
        }
    };
}
